// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerStorageTest is LiquidityBufferControllerTestBase {
  bytes32 internal constant NAMESPACE_SLOT =
    0x3b2b234fed36abf046bfb4ad0b313d656fb25931db6d02ffca2d1db58f59a500;

  uint256 internal constant SWEEP_MIN_DELAY_OFFSET = 0;
  uint256 internal constant LAST_SWEEP_TIMESTAMP_OFFSET = 1;
  uint256 internal constant LIQUID_BUFFER_BPS_OFFSET = 2;
  uint256 internal constant EXPOSURE_CAP_ABS_OFFSET = 3;
  uint256 internal constant EXPOSURE_CAP_BPS_OFFSET = 4;
  uint256 internal constant MAX_FEE_OFFSET = 5;

  function test_namespaceSlotMatchesTheErc7201Derivation() public pure {
    bytes32 expected = keccak256(
      abi.encode(uint256(keccak256('liquiditybuffer.storage.LiquidityBufferController')) - 1)
    ) & ~bytes32(uint256(0xff));

    assertEq(NAMESPACE_SLOT, expected);
    assertEq(uint256(NAMESPACE_SLOT) & 0xff, 0);
  }

  function test_everyFieldLivesAtItsNamespacedSlot() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    _setMaxFee(1e6);

    assertEq(_load(SWEEP_MIN_DELAY_OFFSET), controller.getSweepMinDelay());
    assertEq(_load(LAST_SWEEP_TIMESTAMP_OFFSET), controller.getLastSweepTimestamp());
    assertEq(_load(LIQUID_BUFFER_BPS_OFFSET), controller.getLiquidBufferBps());
    assertEq(_load(EXPOSURE_CAP_ABS_OFFSET), controller.getExposureCapAbs());
    assertEq(_load(EXPOSURE_CAP_BPS_OFFSET), controller.getExposureCapBps());
    assertEq(_load(MAX_FEE_OFFSET), controller.getMaxFee());
  }

  function test_noStateIsWrittenToSequentialSlots() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    for (uint256 slot = 0; slot < 16; slot++) {
      assertEq(vm.load(address(controller), bytes32(slot)), bytes32(0));
    }
  }

  function test_writesLandInTheNamespaceRatherThanShiftingIt(uint256 sweepMinDelay_) public {
    sweepMinDelay_ = bound(sweepMinDelay_, 1, 3650 days);

    vm.prank(admin);
    controller.setSweepMinDelay(sweepMinDelay_);

    assertEq(_load(SWEEP_MIN_DELAY_OFFSET), sweepMinDelay_);
  }

  function _load(uint256 offset) internal view returns (uint256) {
    return uint256(vm.load(address(controller), bytes32(uint256(NAMESPACE_SLOT) + offset)));
  }
}
