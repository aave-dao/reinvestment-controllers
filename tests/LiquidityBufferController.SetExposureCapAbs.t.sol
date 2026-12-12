// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IAccessControl} from '@openzeppelin/contracts/access/IAccessControl.sol';

import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerSetExposureCapAbsTest is LiquidityBufferControllerTestBase {
  function test_setExposureCapAbs() public {
    vm.expectEmit(address(controller));
    emit ILiquidityBufferController.SetExposureCapAbs(EXPOSURE_CAP_ABS, 1_000e6);

    vm.prank(admin);
    controller.setExposureCapAbs(1_000e6);

    assertEq(controller.getExposureCapAbs(), 1_000e6);
    assertEq(controller.getSweepableExcess(), 1_000e6);
  }

  function test_setExposureCapAbs(uint256 exposureCapAbs_) public {
    vm.prank(admin);
    controller.setExposureCapAbs(exposureCapAbs_);

    assertEq(controller.getExposureCapAbs(), exposureCapAbs_);
  }

  function test_setExposureCapAbs_zeroSunsetsController() public {
    vm.prank(admin);
    controller.setExposureCapAbs(0);

    assertEq(controller.getExposureCapAbs(), 0);
    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_setExposureCapAbs_stillAllowsReplenish() public {
    vm.prank(keeper);
    controller.sweepExcess(100_000e6);

    vm.prank(admin);
    controller.setExposureCapAbs(0);

    vm.prank(keeper);
    controller.replenishBuffer(
      100_000e6,
      _encodeAttestation(_defaultTransferSpec(100_000e6)),
      hex'1234'
    );

    assertEq(controller.getSweptAmount(), 0);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED);
  }

  function test_setExposureCapAbs_revertsWith_AccessControlUnauthorizedAccount() public {
    bytes32 adminRole = controller.DEFAULT_ADMIN_ROLE();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        keeper,
        adminRole
      )
    );
    vm.prank(keeper);
    controller.setExposureCapAbs(1_000e6);
  }
}
