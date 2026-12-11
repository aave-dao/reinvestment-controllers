// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IAccessControl} from '@openzeppelin/contracts/access/IAccessControl.sol';
import {PausableUpgradeable} from '@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol';

import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerInitiateWithdrawalTest is LiquidityBufferControllerTestBase {
  uint256 internal constant SWEPT = 400_000e6;

  function setUp() public override {
    super.setUp();

    _sweepExcess(SWEPT);
    _pause();
  }

  function test_initiateWithdrawal() public {
    vm.expectEmit(address(controller));
    emit ILiquidityBufferController.WithdrawalInitiated(SWEPT);

    vm.prank(admin);
    controller.initiateWithdrawal();

    assertEq(wallet.availableBalance(address(usdc), address(controller)), 0);
    assertEq(wallet.withdrawingBalance(address(usdc), address(controller)), SWEPT);
    assertEq(
      wallet.withdrawalBlock(address(usdc), address(controller)),
      block.number + WITHDRAWAL_DELAY
    );
    assertEq(hub.getAssetSwept(assetId), SWEPT);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEPT);
    assertEq(usdc.balanceOf(address(controller)), 0);
    assertEq(usdc.balanceOf(address(wallet)), SWEPT);
  }

  function test_initiateWithdrawal(uint256 burned) public {
    burned = bound(burned, 1, SWEPT - 1);

    vm.prank(admin);
    controller.unpause();

    vm.prank(keeper);
    controller.replenishBuffer(burned, _encodeAttestation(_defaultTransferSpec(burned)), hex'1234');

    vm.prank(pauser);
    controller.pause();

    uint256 remaining = wallet.availableBalance(address(usdc), address(controller));

    vm.expectEmit(address(controller));
    emit ILiquidityBufferController.WithdrawalInitiated(remaining);

    vm.prank(admin);
    controller.initiateWithdrawal();

    assertEq(remaining, SWEPT - burned);
    assertEq(wallet.withdrawingBalance(address(usdc), address(controller)), remaining);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), 0);
  }

  function test_initiateWithdrawal_afterPartialReplenish() public {
    vm.prank(admin);
    controller.unpause();

    vm.prank(keeper);
    controller.replenishBuffer(
      100_000e6,
      _encodeAttestation(_defaultTransferSpec(100_000e6)),
      hex'1234'
    );

    vm.prank(pauser);
    controller.pause();

    vm.prank(admin);
    controller.initiateWithdrawal();

    assertEq(wallet.withdrawingBalance(address(usdc), address(controller)), SWEPT - 100_000e6);
    assertEq(hub.getAssetSwept(assetId), SWEPT - 100_000e6);
  }

  function test_initiateWithdrawal_blocksUnpause() public {
    vm.prank(admin);
    controller.initiateWithdrawal();

    vm.expectRevert(ILiquidityBufferController.WithdrawalInProcess.selector);
    vm.prank(admin);
    controller.unpause();
  }

  function test_initiateWithdrawal_revertsWith_AccessControlUnauthorizedAccount_keeper() public {
    bytes32 adminRole = controller.DEFAULT_ADMIN_ROLE();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        keeper,
        adminRole
      )
    );
    vm.prank(keeper);
    controller.initiateWithdrawal();
  }

  function test_initiateWithdrawal_revertsWith_AccessControlUnauthorizedAccount_pauser() public {
    bytes32 adminRole = controller.DEFAULT_ADMIN_ROLE();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        pauser,
        adminRole
      )
    );
    vm.prank(pauser);
    controller.initiateWithdrawal();
  }

  function test_initiateWithdrawal_revertsWith_ExpectedPause() public {
    vm.prank(admin);
    controller.unpause();

    vm.expectRevert(PausableUpgradeable.ExpectedPause.selector);
    vm.prank(admin);
    controller.initiateWithdrawal();
  }

  function test_initiateWithdrawal_revertsWith_WithdrawalInProcess() public {
    vm.prank(admin);
    controller.initiateWithdrawal();

    vm.expectRevert(ILiquidityBufferController.WithdrawalInProcess.selector);
    vm.prank(admin);
    controller.initiateWithdrawal();
  }

  function test_initiateWithdrawal_revertsWith_InvalidAmount_noAvailableBalance() public {
    vm.prank(admin);
    controller.unpause();

    vm.prank(keeper);
    controller.replenishBuffer(SWEPT, _encodeAttestation(_defaultTransferSpec(SWEPT)), hex'1234');

    vm.prank(pauser);
    controller.pause();

    vm.expectRevert(ILiquidityBufferController.InvalidAmount.selector);
    vm.prank(admin);
    controller.initiateWithdrawal();
  }

  function test_initiateWithdrawal_donationExceedsSwept() public {
    usdc.mint(alice, 1);

    vm.startPrank(alice);
    usdc.approve(address(wallet), 1);
    wallet.depositFor(address(usdc), address(controller), 1);
    vm.stopPrank();

    vm.expectEmit(address(controller));
    emit ILiquidityBufferController.WithdrawalInitiated(SWEPT);

    vm.prank(admin);
    controller.initiateWithdrawal();

    assertEq(wallet.withdrawingBalance(address(usdc), address(controller)), SWEPT);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), 1);

    vm.roll(block.number + WITHDRAWAL_DELAY);

    vm.prank(admin);
    controller.withdraw();

    assertEq(hub.getAssetSwept(assetId), 0);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), 1);
  }
}
