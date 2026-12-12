// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {LiquidityBufferControllerTestBase} from '../LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerSweepExcessGasTest is LiquidityBufferControllerTestBase {
  function test_sweepExcess() public {
    vm.prank(keeper);
    controller.sweepExcess(SWEEPABLE);
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'sweepExcess: first');

    assertEq(controller.getSweptAmount(), SWEEPABLE);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEEPABLE);
    assertEq(usdc.balanceOf(address(controller)), 0);
  }

  function test_sweepExcess_afterMinDelay() public {
    _sweepExcess(SWEEPABLE / 2);
    vm.warp(block.timestamp + SWEEP_MIN_DELAY);

    vm.prank(keeper);
    controller.sweepExcess(SWEEPABLE / 2);
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'sweepExcess: subsequent');

    assertEq(controller.getSweptAmount(), SWEEPABLE);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEEPABLE);
    assertEq(usdc.balanceOf(address(controller)), 0);
  }
}
