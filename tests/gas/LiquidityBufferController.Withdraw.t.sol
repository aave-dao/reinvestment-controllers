// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {LiquidityBufferControllerTestBase} from '../LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerWithdrawGasTest is LiquidityBufferControllerTestBase {
  function test_withdraw() public {
    _sweepExcess(SWEEPABLE);
    _pause();
    vm.prank(admin);
    controller.initiateWithdrawal();
    vm.roll(block.number + WITHDRAWAL_DELAY);

    vm.prank(admin);
    controller.withdraw();
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'withdraw');

    assertEq(hub.getAssetSwept(assetId), 0);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED);
    assertEq(wallet.withdrawingBalance(address(usdc), address(controller)), 0);
    assertEq(usdc.balanceOf(address(controller)), 0);
    assertTrue(controller.paused());
  }
}
