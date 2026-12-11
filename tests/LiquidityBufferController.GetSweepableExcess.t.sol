// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {Math} from '@openzeppelin/contracts/utils/math/Math.sol';

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerGetSweepableExcessTest is LiquidityBufferControllerTestBase {
  function test_getSweepableExcess() public view {
    assertEq(controller.getSweepableExcess(), SWEEPABLE);
  }

  function test_getSweepableExcess(
    uint256 supplied,
    uint256 idle,
    uint256 swept,
    uint256 liquidBufferBps_,
    uint256 exposureCapAbs_,
    uint256 exposureCapBps_
  ) public {
    supplied = bound(supplied, 0, type(uint96).max);
    idle = bound(idle, 0, type(uint96).max);
    swept = bound(swept, 0, type(uint96).max);
    liquidBufferBps_ = bound(liquidBufferBps_, 1, PERCENTAGE_FACTOR - 1);
    exposureCapAbs_ = bound(exposureCapAbs_, 0, type(uint96).max);
    exposureCapBps_ = bound(exposureCapBps_, 1, PERCENTAGE_FACTOR - 1);

    hub.setAccounting(supplied, idle, swept);

    vm.startPrank(admin);
    controller.setLiquidBufferBps(liquidBufferBps_);
    controller.setExposureCapAbs(exposureCapAbs_);
    controller.setExposureCapBps(exposureCapBps_);
    vm.stopPrank();

    uint256 liquidBuffer = Math.mulDiv(
      supplied,
      liquidBufferBps_,
      PERCENTAGE_FACTOR,
      Math.Rounding.Ceil
    );
    uint256 capLimit = Math.min(
      exposureCapAbs_,
      Math.mulDiv(supplied, exposureCapBps_, PERCENTAGE_FACTOR, Math.Rounding.Floor)
    );
    uint256 capRoom = capLimit > swept ? capLimit - swept : 0;
    uint256 expected = idle <= liquidBuffer ? 0 : Math.min(idle - liquidBuffer, capRoom);

    assertEq(controller.getSweepableExcess(), expected);
  }

  function test_getSweepableExcess_zeroWhenNothingSupplied() public {
    hub.setAccounting(0, 0, 0);

    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_getSweepableExcess_zeroWhenIdleIsBelowLiquidBuffer() public {
    hub.setAccounting(SUPPLIED, BUFFER - 1, 0);

    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_getSweepableExcess_zeroWhenIdleEqualsLiquidBuffer() public {
    hub.setAccounting(SUPPLIED, BUFFER, 0);

    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_getSweepableExcess_oneWhenIdleExceedsLiquidBufferByOne() public {
    hub.setAccounting(SUPPLIED, BUFFER + 1, 0);

    assertEq(controller.getSweepableExcess(), 1);
  }

  function test_getSweepableExcess_freeIdleBindsBelowCap() public {
    hub.setAccounting(SUPPLIED, BUFFER + 1_000e6, 0);

    assertEq(controller.getSweepableExcess(), 1_000e6);
  }

  function test_getSweepableExcess_absoluteCapBindsBelowBpsCap() public {
    vm.prank(admin);
    controller.setExposureCapAbs(1_234e6);

    assertEq(controller.getSweepableExcess(), 1_234e6);
  }

  function test_getSweepableExcess_bpsCapBindsBelowAbsoluteCap() public {
    vm.prank(admin);
    controller.setExposureCapBps(250);

    assertEq(controller.getSweepableExcess(), (SUPPLIED * 250) / PERCENTAGE_FACTOR);
  }

  function test_getSweepableExcess_zeroWhenExposureCapAbsIsZero() public {
    vm.prank(admin);
    controller.setExposureCapAbs(0);

    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_getSweepableExcess_reducedBySweptBalance() public {
    vm.prank(keeper);
    controller.sweepExcess(100_000e6);

    assertEq(controller.getSweepableExcess(), SWEEPABLE - 100_000e6);
  }

  function test_getSweepableExcess_zeroWhenSweptEqualsCap() public {
    hub.setAccounting(SUPPLIED, SUPPLIED, SWEEPABLE);

    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_getSweepableExcess_zeroWhenSweptExceedsCap() public {
    hub.setAccounting(SUPPLIED, SUPPLIED, SWEEPABLE + 1);

    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_getSweepableExcess_tracksSweepAndReplenish() public {
    vm.prank(keeper);
    controller.sweepExcess(100_000e6);

    assertEq(controller.getSweepableExcess(), SWEEPABLE - 100_000e6);

    vm.prank(keeper);
    controller.replenishBuffer(
      40_000e6,
      _encodeAttestation(_defaultTransferSpec(40_000e6)),
      hex'1234'
    );

    assertEq(controller.getSweepableExcess(), SWEEPABLE - 60_000e6);
  }

  function test_getSweepableExcess_ignoresWithdrawingBalance() public {
    vm.prank(keeper);
    controller.sweepExcess(100_000e6);

    vm.prank(pauser);
    controller.pause();

    vm.prank(admin);
    controller.initiateWithdrawal();

    assertEq(controller.getSweepableExcess(), SWEEPABLE - 100_000e6);
  }

  function test_getSweepableExcess_roundsLiquidBufferUp() public {
    hub.setAccounting(10_001, 1_001, 0);

    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_getSweepableExcess_roundsCapDown() public {
    hub.setAccounting(10_001, 10_001, 0);

    vm.startPrank(admin);
    controller.setLiquidBufferBps(1);
    controller.setExposureCapBps(5_000);
    vm.stopPrank();

    assertEq(controller.getSweepableExcess(), 5_000);
  }
}
