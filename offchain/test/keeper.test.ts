import {decodeAbiParameters, type PublicClient, type WalletClient} from 'viem';
import {generatePrivateKey, privateKeyToAccount} from 'viem/accounts';
import {beforeEach, describe, expect, it, vi} from 'vitest';
import {encodeBurnIntent} from '../src/circle/burnIntent.js';
import {GatewayApiError, getGatewayBalance, requestAttestation} from '../src/circle/client.js';
import type {Config} from '../src/config.js';
import type {Deployment} from '../src/deployment.js';
import {
  getShortfall,
  planReplenish,
  planSweep,
  tick,
  type KeeperContext,
  type KeeperState,
} from '../src/keeper.js';

vi.mock('../src/circle/client.js', async (importOriginal) => ({
  ...(await importOriginal<typeof import('../src/circle/client.js')>()),
  getGatewayBalance: vi.fn(),
  requestAttestation: vi.fn(),
}));

const USDC = 1_000_000n;
const MAX_FEE = 1_100_000n;

const config: Config = {
  CHAIN: 'mainnet',
  RPC_URL: 'https://rpc.example',
  CONTROLLER_ADDRESS: '0x1111111111111111111111111111111111111111',
  CIRCLE_GATEWAY_API_URL: 'https://gateway-api.circle.com',
  POLL_INTERVAL_SECONDS: 300,
  MIN_SWEEP_AMOUNT: 100_000n * USDC,
  SWEEP_HAIRCUT_BPS: 10n,
  MIN_REPLENISH_AMOUNT: 1_000n * USDC,
  MAX_REPLENISH_AMOUNT: 10_000_000n * USDC,
  BURN_INTENT_VALIDITY_BLOCKS: 7_200n,
  kms: {KMS_PROVIDER: 'aws', AWS_KMS_KEY_ID: 'alias/keeper', AWS_REGION: 'us-east-1'},
};

const deployment: Deployment = {
  controller: '0x1111111111111111111111111111111111111111',
  hub: '0x2222222222222222222222222222222222222222',
  assetId: 3n,
  gatewayWallet: '0x3333333333333333333333333333333333333333',
  gatewayMinter: '0x4444444444444444444444444444444444444444',
  usdc: '0x5555555555555555555555555555555555555555',
  domain: 0,
};

function balancedState(overrides: Partial<KeeperState> = {}): KeeperState {
  return {
    blockNumber: 24_000_000n,
    timestamp: 1_760_000_000n,
    paused: false,
    supplied: 100_000_000n * USDC,
    idle: 20_000_000n * USDC,
    swept: 30_000_000n * USDC,
    maxFee: MAX_FEE,
    liquidBufferBps: 2_000n,
    exposureCapAbs: 50_000_000n * USDC,
    exposureCapBps: 5_000n,
    sweepableExcess: 0n,
    lastSweepTimestamp: 0n,
    sweepMinDelay: 86_400n,
    ...overrides,
  };
}

describe('getShortfall', () => {
  it('is zero when idle covers the buffer and swept is within the cap', () => {
    expect(getShortfall(balancedState())).toBe(0n);
  });

  it('rounds the liquid buffer up like percentMulUp', () => {
    expect(
      getShortfall(
        balancedState({supplied: 100_001n, liquidBufferBps: 1_000n, idle: 10_000n, swept: 0n}),
      ),
    ).toBe(1n);
  });

  it('measures over-exposure against the lower of the absolute and relative caps', () => {
    expect(getShortfall(balancedState({exposureCapAbs: 25_000_000n * USDC}))).toBe(
      5_000_000n * USDC,
    );
    expect(getShortfall(balancedState({exposureCapBps: 2_000n}))).toBe(10_000_000n * USDC);
  });

  it('takes the larger of the liquidity and exposure shortfalls', () => {
    expect(getShortfall(balancedState({idle: 15_000_000n * USDC, exposureCapBps: 2_800n}))).toBe(
      5_000_000n * USDC,
    );
  });
});

describe('planReplenish', () => {
  it('does nothing below the minimum replenishment', () => {
    expect(planReplenish(balancedState({idle: 19_999_500n * USDC}), config)).toBe(0n);
  });

  it('nets the pre-paid fee out of the shortfall', () => {
    expect(planReplenish(balancedState({idle: 15_000_000n * USDC}), config)).toBe(
      5_000_000n * USDC - MAX_FEE,
    );
  });

  it('caps a single replenishment at the per-transfer maximum', () => {
    expect(planReplenish(balancedState({idle: 5_000_000n * USDC}), config)).toBe(
      10_000_000n * USDC,
    );
  });

  it('withdraws at least one unit when the fee alone covers the shortfall', () => {
    expect(
      planReplenish(balancedState({idle: 20_000_000n * USDC - 500_000n}), {
        ...config,
        MIN_REPLENISH_AMOUNT: 1n,
      }),
    ).toBe(1n);
  });

  it('never replenishes more than swept less the fee', () => {
    expect(planReplenish(balancedState({idle: 0n, swept: 3_000_000n * USDC}), config)).toBe(
      3_000_000n * USDC - MAX_FEE,
    );
    expect(planReplenish(balancedState({idle: 0n, swept: MAX_FEE}), config)).toBe(0n);
  });

  describe('with a buffer floor below the liquid buffer', () => {
    const floored = {...config, BUFFER_FLOOR_BPS: 1_000n};

    it('waits above the buffer floor even with a buffer shortfall', () => {
      expect(planReplenish(balancedState({idle: 15_000_000n * USDC}), floored)).toBe(0n);
    });

    it('restores the full buffer once idle falls below the floor', () => {
      expect(
        planReplenish(balancedState({idle: 9_000_000n * USDC}), {
          ...floored,
          MAX_REPLENISH_AMOUNT: 20_000_000n * USDC,
        }),
      ).toBe(11_000_000n * USDC - MAX_FEE);
    });

    it('replenishes over-exposure without waiting for the floor', () => {
      expect(planReplenish(balancedState({exposureCapAbs: 25_000_000n * USDC}), floored)).toBe(
        5_000_000n * USDC - MAX_FEE,
      );
    });
  });

  it('clamps a floor above the liquid buffer to it', () => {
    expect(
      planReplenish(balancedState({idle: 19_000_000n * USDC}), {
        ...config,
        BUFFER_FLOOR_BPS: 3_000n,
      }),
    ).toBe(1_000_000n * USDC - MAX_FEE);
    expect(planReplenish(balancedState(), {...config, BUFFER_FLOOR_BPS: 3_000n})).toBe(0n);
  });
});

describe('planSweep', () => {
  const sweepable = balancedState({sweepableExcess: 500_000n * USDC});

  it('sweeps the sweepable excess less the haircut', () => {
    expect(planSweep(sweepable, config)).toBe(499_500n * USDC);
  });

  it('sweeps the full sweepable excess without a haircut', () => {
    expect(planSweep(sweepable, {...config, SWEEP_HAIRCUT_BPS: 0n})).toBe(500_000n * USDC);
  });

  it('does nothing when the amount after the haircut is below the minimum sweep', () => {
    expect(planSweep({...sweepable, sweepableExcess: 100_050n * USDC}, config)).toBe(0n);
  });

  it('waits for the minimum delay', () => {
    expect(
      planSweep({...sweepable, lastSweepTimestamp: sweepable.timestamp - 86_399n}, config),
    ).toBe(0n);
  });

  it('does not sweep while there is a shortfall', () => {
    expect(planSweep({...sweepable, idle: 15_000_000n * USDC}, config)).toBe(0n);
  });
});

describe('tick', () => {
  const account = privateKeyToAccount(generatePrivateKey());
  const attestation = {
    transferId: 'id',
    attestation: '0xa77e57' as const,
    signature: '0x5167' as const,
    expirationBlock: '24000050',
  };

  let state: KeeperState;
  let writes: {functionName: string; args: readonly unknown[]}[];
  let reads: {functionName: string; args?: readonly unknown[]; blockTag?: string}[];
  let fee: {balance: bigint; allowance: bigint};
  let gateway: {onchain: bigint};
  let nonces: {pending: number; latest: number};
  let ctx: KeeperContext;

  beforeEach(() => {
    state = balancedState();
    writes = [];
    reads = [];
    fee = {balance: 10n * USDC, allowance: 10n * USDC};
    gateway = {onchain: state.swept};
    nonces = {pending: 0, latest: 0};
    vi.mocked(requestAttestation).mockReset().mockResolvedValue(attestation);
    vi.mocked(getGatewayBalance).mockReset().mockResolvedValue(state.swept);

    const views: Record<string, () => unknown> = {
      paused: () => state.paused,
      getAddedAssets: () => state.supplied,
      getAssetLiquidity: () => state.idle,
      getAssetSwept: () => state.swept,
      getMaxFee: () => state.maxFee,
      getLiquidBufferBps: () => state.liquidBufferBps,
      getExposureCapAbs: () => state.exposureCapAbs,
      getExposureCapBps: () => state.exposureCapBps,
      getSweepableExcess: () => state.sweepableExcess,
      getLastSweepTimestamp: () => state.lastSweepTimestamp,
      getSweepMinDelay: () => state.sweepMinDelay,
      withdrawalDelay: () => 100n,
      availableBalance: () => gateway.onchain,
      balanceOf: () => fee.balance,
      allowance: () => fee.allowance,
    };

    const publicClient = {
      getBlock: async () => ({number: state.blockNumber, timestamp: state.timestamp}),
      getTransactionCount: async ({blockTag}: {blockTag: 'pending' | 'latest'}) => nonces[blockTag],
      readContract: async (read: {
        functionName: string;
        args?: readonly unknown[];
        blockTag?: string;
      }) => {
        reads.push({functionName: read.functionName, args: read.args, blockTag: read.blockTag});
        return views[read.functionName]!();
      },
      simulateContract: async (request: {functionName: string; args: readonly unknown[]}) => ({
        request,
      }),
      waitForTransactionReceipt: async () => ({status: 'success'}),
    };
    const walletClient = {
      writeContract: async (request: {functionName: string; args: readonly unknown[]}) => {
        writes.push({functionName: request.functionName, args: request.args});
        return '0xhash';
      },
    };

    ctx = {
      config,
      account,
      deployment,
      publicClient: publicClient as unknown as PublicClient,
      walletClient: walletClient as unknown as WalletClient,
    };
  });

  it('does nothing while the controller is paused', async () => {
    state = balancedState({paused: true, idle: 0n});
    expect(await tick(ctx)).toBe('paused');
    expect(writes).toEqual([]);
  });

  it('sweeps when nothing needs replenishing', async () => {
    state = balancedState({sweepableExcess: 500_000n * USDC});
    expect(await tick(ctx)).toBe('swept');
    expect(writes).toEqual([{functionName: 'sweepExcess', args: [499_500n * USDC]}]);
  });

  it('replenishes the shortfall through a signed, attested burn intent', async () => {
    state = balancedState({idle: 15_000_000n * USDC, sweepableExcess: 500_000n * USDC});
    expect(await tick(ctx)).toBe('replenished');

    const [burnIntent, signature] = vi.mocked(requestAttestation).mock.calls[0]!.slice(1) as [
      Parameters<typeof encodeBurnIntent>[0],
      `0x${string}`,
    ];
    expect(burnIntent.spec.value).toBe(5_000_000n * USDC - MAX_FEE);
    expect(burnIntent.maxFee).toBe(MAX_FEE);
    expect(burnIntent.maxBlockHeight).toBe(state.blockNumber + 100n + 7_200n);
    expect(decodeAbiParameters([{type: 'bytes'}, {type: 'bytes'}], signature)[1]).toBe(
      encodeBurnIntent(burnIntent),
    );
    expect(writes).toEqual([
      {
        functionName: 'replenishBuffer',
        args: [5_000_000n * USDC - MAX_FEE, attestation.attestation, attestation.signature],
      },
    ]);
    expect(ctx.pending).toBeUndefined();
  });

  it('resends the same burn intent after a failed attestation request', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(requestAttestation).mockRejectedValueOnce(new Error('timeout'));

    await expect(tick(ctx)).rejects.toThrow('timeout');
    const pending = ctx.pending;
    expect(pending).toBeDefined();
    expect(writes).toEqual([]);

    expect(await tick(ctx)).toBe('replenished');
    const [first, second] = vi.mocked(requestAttestation).mock.calls;
    expect(second).toEqual(first);
    expect(writes).toHaveLength(1);
  });

  it('drops a burn intent that Circle rejects', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(requestAttestation).mockRejectedValueOnce(
      new GatewayApiError(400, '{"message":"transfer spec has already been used"}'),
    );

    await expect(tick(ctx)).rejects.toBeInstanceOf(GatewayApiError);
    expect(ctx.pending).toBeUndefined();
    expect(writes).toEqual([]);
  });

  it('drops an attestation that has expired', async () => {
    state = balancedState({idle: 15_000_000n * USDC, blockNumber: 24_000_050n});
    expect(await tick(ctx)).toBe('expired');
    expect(writes).toEqual([]);
    expect(ctx.pending).toBeUndefined();
  });

  it('waits for Circle to index the balance before signing a replenishment', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(getGatewayBalance).mockResolvedValue(0n);

    expect(await tick(ctx)).toBe('awaiting-balance');
    expect(getGatewayBalance).toHaveBeenCalledWith(
      config.CIRCLE_GATEWAY_API_URL,
      deployment.domain,
      deployment.controller,
    );
    expect(ctx.pending).toBeUndefined();
    expect(requestAttestation).not.toHaveBeenCalled();
    expect(writes).toEqual([]);
  });

  it('sizes the replenishment down to the Gateway balance', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(getGatewayBalance).mockResolvedValue(5_000_000n * USDC - 1n);
    gateway.onchain = 5_000_000n * USDC - 1n;

    expect(await tick(ctx)).toBe('replenished');
    expect(writes).toEqual([
      {
        functionName: 'replenishBuffer',
        args: [5_000_000n * USDC - 1n - MAX_FEE, attestation.attestation, attestation.signature],
      },
    ]);
  });

  it('waits when the Gateway balance does not cover the fee', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(getGatewayBalance).mockResolvedValue(MAX_FEE);
    gateway.onchain = MAX_FEE;

    expect(await tick(ctx)).toBe('awaiting-balance');
    expect(requestAttestation).not.toHaveBeenCalled();
  });

  it('drops an unattested replenishment once it is no longer needed', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(requestAttestation).mockRejectedValueOnce(new Error('timeout'));
    await expect(tick(ctx)).rejects.toThrow('timeout');
    expect(ctx.pending).toBeDefined();

    state = balancedState();
    expect(await tick(ctx)).toBe('idle');
    expect(ctx.pending).toBeUndefined();
    expect(requestAttestation).toHaveBeenCalledTimes(1);
    expect(writes).toEqual([]);
  });

  it('waits while a keeper transaction is still in flight', async () => {
    state = balancedState({sweepableExcess: 500_000n * USDC});
    nonces = {pending: 1, latest: 0};

    expect(await tick(ctx)).toBe('awaiting-transaction');
    expect(writes).toEqual([]);
  });

  it('waits while Circle and the finalized chain disagree on the balance', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(getGatewayBalance).mockResolvedValue(state.swept - 5_000_000n * USDC);

    expect(await tick(ctx)).toBe('awaiting-balance');
    expect(ctx.pending).toBeUndefined();
    expect(requestAttestation).not.toHaveBeenCalled();
    expect(writes).toEqual([]);
  });

  it('does not sweep while the balance is unsettled', async () => {
    state = balancedState({sweepableExcess: 500_000n * USDC});
    gateway.onchain = state.swept + 500_000n * USDC;

    expect(await tick(ctx)).toBe('awaiting-balance');
    expect(writes).toEqual([]);
  });

  it('reads the on-chain balance at the finalized block', async () => {
    await tick(ctx);
    expect(reads).toContainEqual({
      functionName: 'availableBalance',
      args: [deployment.usdc, deployment.controller],
      blockTag: 'finalized',
    });
  });

  it('settles an attested replenishment while the balance is unsettled', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    const simulateContract = ctx.publicClient.simulateContract;
    ctx.publicClient.simulateContract = (async () => {
      throw new Error('rpc down');
    }) as unknown as PublicClient['simulateContract'];
    await expect(tick(ctx)).rejects.toThrow('rpc down');
    expect(ctx.pending?.attestation).toEqual(attestation);

    ctx.publicClient.simulateContract = simulateContract;
    vi.mocked(getGatewayBalance).mockResolvedValue(state.swept - 5_000_000n * USDC);
    expect(await tick(ctx)).toBe('replenished');
    expect(requestAttestation).toHaveBeenCalledTimes(1);
    expect(writes).toHaveLength(1);
  });

  it('holds an unattested replenishment until Circle has indexed the balance', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    vi.mocked(requestAttestation).mockRejectedValueOnce(new Error('timeout'));
    await expect(tick(ctx)).rejects.toThrow('timeout');
    const pending = ctx.pending;

    vi.mocked(getGatewayBalance).mockResolvedValue(0n);
    expect(await tick(ctx)).toBe('awaiting-balance');
    expect(ctx.pending).toBe(pending);
    expect(requestAttestation).toHaveBeenCalledTimes(1);

    vi.mocked(getGatewayBalance).mockResolvedValue(state.swept);
    expect(await tick(ctx)).toBe('replenished');
    expect(requestAttestation).toHaveBeenCalledTimes(2);
  });

  it('refuses to sign when the keeper cannot fund the fee', async () => {
    state = balancedState({idle: 15_000_000n * USDC});
    fee.allowance = 0n;

    await expect(tick(ctx)).rejects.toThrow('allowance');
    expect(requestAttestation).not.toHaveBeenCalled();
    expect(ctx.pending).toBeUndefined();
  });

  it('throws when the transaction reverts', async () => {
    state = balancedState({sweepableExcess: 500_000n * USDC});
    ctx.publicClient.waitForTransactionReceipt = (async () => ({
      status: 'reverted',
    })) as unknown as PublicClient['waitForTransactionReceipt'];

    await expect(tick(ctx)).rejects.toThrow('sweepExcess reverted in 0xhash');
  });
});
