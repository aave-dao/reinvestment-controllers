// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {Initializable} from '@openzeppelin/contracts/proxy/utils/Initializable.sol';

import {LiquidityBufferController} from '../src/LiquidityBufferController.sol';
import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {MockBadGatewayWallet} from './mocks/MockBadGatewayWallet.sol';
import {MockHub} from './mocks/MockHub.sol';
import {MockUSDC} from './mocks/MockUSDC.sol';
import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerConstructorTest is LiquidityBufferControllerTestBase {
  function test_constructor() public view {
    assertEq(address(implementation.GATEWAY_WALLET()), address(wallet));
    assertEq(address(implementation.GATEWAY_MINTER()), address(minter));
    assertEq(address(implementation.HUB()), address(hub));
    assertEq(address(implementation.USDC()), address(usdc));
    assertEq(implementation.ASSET_ID(), hub.USDC_ASSET_ID());
    assertEq(implementation.DOMAIN(), wallet.domain());
  }

  function test_constructor_definesDistinctRoleIdentifiers() public view {
    assertEq(implementation.KEEPER_ROLE(), keccak256('KEEPER_ROLE'));
    assertEq(implementation.PAUSER_ROLE(), keccak256('PAUSER_ROLE'));
    assertNotEq(implementation.KEEPER_ROLE(), implementation.PAUSER_ROLE());
    assertNotEq(implementation.KEEPER_ROLE(), implementation.DEFAULT_ADMIN_ROLE());
  }

  function test_constructor_leavesImplementationUnconfigured() public view {
    assertEq(implementation.getSweepMinDelay(), 0);
    assertEq(implementation.getLastSweepTimestamp(), 0);
    assertEq(implementation.getExposureCapAbs(), 0);
    assertEq(implementation.getExposureCapBps(), 0);
    assertEq(implementation.getLiquidBufferBps(), 0);
    assertEq(implementation.getMaxFee(), 0);
    assertFalse(implementation.hasRole(implementation.DEFAULT_ADMIN_ROLE(), admin));
  }

  function test_constructor_resolvesAssetIdFromHub() public {
    MockUSDC otherToken = new MockUSDC();
    MockHub otherHub = new MockHub(address(otherToken));

    wallet.setTokenSupported(address(otherToken), true);
    minter.setTokenSupported(address(otherToken), true);

    LiquidityBufferController other = new LiquidityBufferController(
      address(wallet),
      address(minter),
      address(otherHub),
      address(otherToken)
    );

    assertEq(other.ASSET_ID(), otherHub.USDC_ASSET_ID());
  }

  function test_constructor_revertsWith_InvalidZeroAddress_gatewayWallet() public {
    vm.expectRevert(ILiquidityBufferController.InvalidZeroAddress.selector);
    new LiquidityBufferController(address(0), address(minter), address(hub), address(usdc));
  }

  function test_constructor_revertsWith_InvalidZeroAddress_gatewayMinter() public {
    vm.expectRevert(ILiquidityBufferController.InvalidZeroAddress.selector);
    new LiquidityBufferController(address(wallet), address(0), address(hub), address(usdc));
  }

  function test_constructor_revertsWith_InvalidZeroAddress_hub() public {
    vm.expectRevert(ILiquidityBufferController.InvalidZeroAddress.selector);
    new LiquidityBufferController(address(wallet), address(minter), address(0), address(usdc));
  }

  function test_constructor_revertsWith_InvalidZeroAddress_usdc() public {
    vm.expectRevert(ILiquidityBufferController.InvalidZeroAddress.selector);
    new LiquidityBufferController(address(wallet), address(minter), address(hub), address(0));
  }

  function test_constructor_revertsWith_InvalidDomain_minterDomainMismatch() public {
    minter.setDomain(1);

    vm.expectRevert(ILiquidityBufferController.InvalidDomain.selector);
    new LiquidityBufferController(address(wallet), address(minter), address(hub), address(usdc));
  }

  function test_constructor_revertsWith_InvalidGatewayConfiguration_sameAddress() public {
    vm.expectRevert(ILiquidityBufferController.InvalidGatewayConfiguration.selector);
    new LiquidityBufferController(address(wallet), address(wallet), address(hub), address(usdc));
  }

  /// @dev The minter does not expose {domainSeparator}, so the probe reverts without data
  function test_constructor_revertsWith_swappedGatewayAddresses() public {
    vm.expectRevert();
    new LiquidityBufferController(address(minter), address(wallet), address(hub), address(usdc));
  }

  function test_constructor_revertsWith_InvalidGatewayConfiguration_walletWithoutDomainSeparator()
    public
  {
    MockBadGatewayWallet badWallet = new MockBadGatewayWallet();

    vm.expectRevert(ILiquidityBufferController.InvalidGatewayConfiguration.selector);
    new LiquidityBufferController(address(badWallet), address(minter), address(hub), address(usdc));
  }

  function test_constructor_revertsWith_InvalidGatewayConfiguration_walletTokenUnsupported()
    public
  {
    wallet.setTokenSupported(address(usdc), false);

    vm.expectRevert(ILiquidityBufferController.InvalidGatewayConfiguration.selector);
    new LiquidityBufferController(address(wallet), address(minter), address(hub), address(usdc));
  }

  function test_constructor_revertsWith_InvalidGatewayConfiguration_minterTokenUnsupported()
    public
  {
    minter.setTokenSupported(address(usdc), false);

    vm.expectRevert(ILiquidityBufferController.InvalidGatewayConfiguration.selector);
    new LiquidityBufferController(address(wallet), address(minter), address(hub), address(usdc));
  }

  function test_constructor_revertsWith_AssetNotListed_underlyingUnknownToHub() public {
    address unlisted = makeAddr('unlisted');

    vm.expectRevert(MockHub.AssetNotListed.selector);
    new LiquidityBufferController(address(wallet), address(minter), address(hub), unlisted);
  }
}
