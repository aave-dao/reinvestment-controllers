// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IERC1271} from '@openzeppelin/contracts/interfaces/IERC1271.sol';

import {LiquidityBufferControllerTestBase} from '../LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerIsValidSignatureGasTest is LiquidityBufferControllerTestBase {
  function test_isValidSignature() public {
    _sweepExcess(SWEEPABLE);
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(SWEEPABLE / 2));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    bytes4 result = controller.isValidSignature(digest, signature);
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'isValidSignature');

    assertEq(result, IERC1271.isValidSignature.selector);
  }
}
