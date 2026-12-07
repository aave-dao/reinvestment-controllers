// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {CommonBase} from 'forge-std/Base.sol';
import {StdCheats} from 'forge-std/StdCheats.sol';
import {StdUtils} from 'forge-std/StdUtils.sol';
import {Math} from '@openzeppelin/contracts/utils/math/Math.sol';

import {LiquidityBufferController} from '../../src/LiquidityBufferController.sol';

import {MockGatewayMinter} from '../mocks/MockGatewayMinter.sol';
import {MockGatewayWallet} from '../mocks/MockGatewayWallet.sol';
import {MockHub} from '../mocks/MockHub.sol';
import {MockUSDC} from '../mocks/MockUSDC.sol';
import {GatewayPayloads} from '../utils/GatewayPayloads.sol';

contract LiquidityBufferControllerHandler is CommonBase, StdCheats, StdUtils, GatewayPayloads {
  error OnlySelf();

  LiquidityBufferController internal immutable CONTROLLER;
  MockHub internal immutable HUB;
  MockGatewayWallet internal immutable WALLET;
  MockGatewayMinter internal immutable MINTER;
  MockUSDC internal immutable USDC;
  address internal immutable ADMIN;
  address internal immutable KEEPER;
  address internal immutable PAUSER;

  uint256 public fullExitFailures;

  constructor(
    LiquidityBufferController controller,
    MockHub hub,
    MockGatewayWallet wallet,
    MockUSDC usdc,
    address admin,
    address keeper,
    address pauser
  ) {
    CONTROLLER = controller;
    HUB = hub;
    WALLET = wallet;
    MINTER = MockGatewayMinter(address(controller.GATEWAY_MINTER()));
    USDC = usdc;
    ADMIN = admin;
    KEEPER = keeper;
    PAUSER = pauser;

    _setPayloadContext(
      address(wallet),
      address(controller.GATEWAY_MINTER()),
      address(usdc),
      address(controller)
    );
  }

  function sweepExcess(uint256 amount) external {
    if (CONTROLLER.paused()) return;

    uint256 sweepable = CONTROLLER.getSweepableExcess();
    if (sweepable == 0) return;

    amount = bound(amount, 1, sweepable);

    vm.warp(block.timestamp + CONTROLLER.getSweepMinDelay() + 1);
    vm.prank(KEEPER);
    CONTROLLER.sweepExcess(amount);
  }

  function replenishBuffer(uint256 amount, uint256 actualFee) external {
    if (CONTROLLER.paused()) return;

    uint256 maxFee = CONTROLLER.getMaxFee();
    uint256 swept = CONTROLLER.getSweptAmount();
    if (swept <= maxFee) return;

    actualFee = bound(actualFee, 0, maxFee);

    uint256 available = WALLET.availableBalance(address(USDC), address(CONTROLLER));
    if (available <= actualFee) return;

    uint256 replenishable = Math.min(swept - maxFee, available - actualFee);
    if (replenishable == 0) return;

    amount = bound(amount, 1, replenishable);

    MINTER.setNextFee(actualFee);
    vm.prank(KEEPER);
    CONTROLLER.replenishBuffer(
      amount,
      _encodeAttestation(_defaultTransferSpec(amount)),
      'signature'
    );
  }

  /// @dev A Gateway balance above what the Hub swept is a donation, or a fee {replenishBuffer}
  /// pre-paid but Circle did not charge, and neither is reclaimable. Once swept reaches zero
  /// there is nothing left for the Hub to exit
  function fullExit(uint256 blocksAhead) external {
    uint256 available = WALLET.availableBalance(address(USDC), address(CONTROLLER));
    if (available == 0) return;
    if (CONTROLLER.getSweptAmount() == 0) return;

    try this.executeFullExit(blocksAhead) {} catch {
      fullExitFailures++;
    }
  }

  function executeFullExit(uint256 blocksAhead) external {
    require(msg.sender == address(this), OnlySelf());

    vm.prank(PAUSER);
    CONTROLLER.pause();
    vm.prank(ADMIN);
    CONTROLLER.initiateWithdrawal();

    vm.roll(WALLET.withdrawalBlock(address(USDC), address(CONTROLLER)) + bound(blocksAhead, 0, 10));
    vm.prank(ADMIN);
    CONTROLLER.withdraw();
    vm.prank(ADMIN);
    CONTROLLER.unpause();
  }

  function supplyToHub(uint256 amount) external {
    HUB.add(bound(amount, 1, 10_000_000e6));
  }
}
