// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IAccessControl} from '@openzeppelin/contracts/access/IAccessControl.sol';

import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerSetSweepMinDelayTest is LiquidityBufferControllerTestBase {
  function test_setSweepMinDelay() public {
    vm.expectEmit(address(controller));
    emit ILiquidityBufferController.SetSweepMinDelay(SWEEP_MIN_DELAY, 7 days);

    vm.prank(admin);
    controller.setSweepMinDelay(7 days);

    assertEq(controller.getSweepMinDelay(), 7 days);
  }

  function test_setSweepMinDelay(uint256 sweepMinDelay_) public {
    sweepMinDelay_ = bound(sweepMinDelay_, 1, 3650 days);

    vm.prank(admin);
    controller.setSweepMinDelay(sweepMinDelay_);

    assertEq(controller.getSweepMinDelay(), sweepMinDelay_);
  }

  function test_setSweepMinDelay_appliesToTheNextSweep() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.prank(admin);
    controller.setSweepMinDelay(1);

    vm.warp(block.timestamp + 2);

    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    assertEq(controller.getSweptAmount(), 2_000e6);
  }

  function test_setSweepMinDelay_revertsWith_AccessControlUnauthorizedAccount() public {
    bytes32 adminRole = controller.DEFAULT_ADMIN_ROLE();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        keeper,
        adminRole
      )
    );
    vm.prank(keeper);
    controller.setSweepMinDelay(7 days);
  }

  function test_setSweepMinDelay_revertsWith_InvalidAmount() public {
    vm.expectRevert(ILiquidityBufferController.InvalidAmount.selector);
    vm.prank(admin);
    controller.setSweepMinDelay(0);
  }
}
