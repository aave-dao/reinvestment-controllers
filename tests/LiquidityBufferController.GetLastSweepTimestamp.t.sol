// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerGetLastSweepTimestampTest is LiquidityBufferControllerTestBase {
  function test_getLastSweepTimestamp() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    assertEq(controller.getLastSweepTimestamp(), block.timestamp);
  }

  function test_getLastSweepTimestamp(uint256 elapsed) public {
    elapsed = bound(elapsed, SWEEP_MIN_DELAY, 365 days);

    vm.warp(block.timestamp + elapsed);

    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    assertEq(controller.getLastSweepTimestamp(), block.timestamp);
  }

  function test_getLastSweepTimestamp_isZeroBeforeAnySweep() public view {
    assertEq(controller.getLastSweepTimestamp(), 0);
  }

  function test_getLastSweepTimestamp_advancesOnEachSweep() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    uint256 first = controller.getLastSweepTimestamp();

    vm.warp(block.timestamp + SWEEP_MIN_DELAY);

    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    assertEq(controller.getLastSweepTimestamp(), first + SWEEP_MIN_DELAY);
  }

  function test_getLastSweepTimestamp_isUnchangedByReplenish() public {
    vm.prank(keeper);
    controller.sweepExcess(100_000e6);

    uint256 swept = controller.getLastSweepTimestamp();

    vm.warp(block.timestamp + SWEEP_MIN_DELAY);

    uint256 amount = 50_000e6;
    vm.prank(keeper);
    controller.replenishBuffer(amount, _encodeAttestation(_defaultTransferSpec(amount)), hex'1234');

    assertEq(controller.getLastSweepTimestamp(), swept);
  }

  function test_getLastSweepTimestamp_marksWhenTheNextSweepUnlocks() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    uint256 unlocksAt = controller.getLastSweepTimestamp() + controller.getSweepMinDelay();

    vm.warp(unlocksAt - 1);
    vm.expectRevert(ILiquidityBufferController.SweepMinDelayNotElapsed.selector);
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.warp(unlocksAt);
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    assertEq(controller.getLastSweepTimestamp(), unlocksAt);
  }
}
