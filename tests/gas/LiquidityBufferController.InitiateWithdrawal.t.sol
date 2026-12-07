// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {LiquidityBufferControllerTestBase} from '../LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerInitiateWithdrawalGasTest is LiquidityBufferControllerTestBase {
  function test_initiateWithdrawal() public {
    _sweepExcess(SWEEPABLE);
    _pause();

    vm.prank(admin);
    controller.initiateWithdrawal();
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'initiateWithdrawal');

    assertEq(wallet.availableBalance(address(usdc), address(controller)), 0);
    assertEq(wallet.withdrawingBalance(address(usdc), address(controller)), SWEEPABLE);
    assertEq(hub.getAssetSwept(assetId), SWEEPABLE);
  }
}
