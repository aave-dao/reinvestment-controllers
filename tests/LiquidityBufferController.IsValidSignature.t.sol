// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IERC1271} from '@openzeppelin/contracts/interfaces/IERC1271.sol';
import {ECDSA} from '@openzeppelin/contracts/utils/cryptography/ECDSA.sol';
import {PausableUpgradeable} from '@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol';
import {TransferSpec} from '@circle-gateway/src/lib/TransferSpec.sol';
import {TransferSpecLib} from '@circle-gateway/src/lib/TransferSpecLib.sol';

import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerIsValidSignatureTest is LiquidityBufferControllerTestBase {
  uint256 internal constant SWEPT = 400_000e6;
  uint256 internal constant FEE = 1e6;

  function setUp() public override {
    super.setUp();

    _sweepExcess(SWEPT);
  }

  function test_isValidSignature() public view {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(SWEPT / 2));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    assertEq(controller.isValidSignature(digest, signature), IERC1271.isValidSignature.selector);
  }

  function test_isValidSignature(uint256 value) public view {
    value = bound(value, 1, SWEPT);
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(value));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    assertEq(controller.isValidSignature(digest, signature), IERC1271.isValidSignature.selector);
  }

  function test_isValidSignature_atFullSweptBalance() public view {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(SWEPT));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    assertEq(controller.isValidSignature(digest, signature), IERC1271.isValidSignature.selector);
  }

  function test_isValidSignature_withFeeAtTheConfiguredMaximum() public {
    _setMaxFee(FEE);

    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6), FEE);
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    assertEq(controller.isValidSignature(digest, signature), IERC1271.isValidSignature.selector);
  }

  function test_isValidSignature_withFeeBelowTheConfiguredMaximum_atSweptLessMaxFee() public {
    _setMaxFee(FEE);

    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(SWEPT - FEE), FEE - 1);
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    assertEq(controller.isValidSignature(digest, signature), IERC1271.isValidSignature.selector);
  }

  function test_isValidSignature_signedByAdmin() public view {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(adminPrivateKey, intent);

    assertEq(controller.isValidSignature(digest, signature), IERC1271.isValidSignature.selector);
  }

  function test_isValidSignature_afterUnpause() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.prank(pauser);
    controller.pause();

    vm.prank(admin);
    controller.unpause();

    assertEq(controller.isValidSignature(digest, signature), IERC1271.isValidSignature.selector);
  }

  function test_isValidSignature_revertsWith_EnforcedPause() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.prank(pauser);
    controller.pause();

    vm.expectRevert(PausableUpgradeable.EnforcedPause.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_HashMismatch() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.HashMismatch.selector);
    controller.isValidSignature(keccak256('not the digest'), signature);
  }

  function test_isValidSignature_revertsWith_HashMismatch_digestOfADifferentBurnIntent() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    bytes memory otherIntent = _encodeBurnIntent(_defaultTransferSpec(2_000e6));
    (bytes32 otherDigest, ) = _signBurnIntent(keeperPrivateKey, otherIntent);

    vm.expectRevert(ILiquidityBufferController.HashMismatch.selector);
    controller.isValidSignature(otherDigest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidSignature_signerLacksKeeperRole() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(alicePrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.InvalidSignature.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidSignature_afterKeeperRoleIsRevoked() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    bytes32 keeperRole = controller.KEEPER_ROLE();

    vm.prank(admin);
    controller.revokeRole(keeperRole, keeper);

    vm.expectRevert(ILiquidityBufferController.InvalidSignature.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidSignature_signedOverAnotherDigest() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (bytes32 digest, ) = _signBurnIntent(keeperPrivateKey, intent);

    (uint8 v, bytes32 r, bytes32 s) = vm.sign(keeperPrivateKey, keccak256('another digest'));
    bytes memory signature = abi.encode(abi.encodePacked(r, s, v), intent);

    vm.expectRevert(ILiquidityBufferController.InvalidSignature.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_ECDSAInvalidSignatureLength() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6));
    (bytes32 digest, ) = _signBurnIntent(keeperPrivateKey, intent);
    bytes memory signature = abi.encode(hex'1234', intent);

    vm.expectRevert(abi.encodeWithSelector(ECDSA.ECDSAInvalidSignatureLength.selector, 2));
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidElementCount_burnIntentSetWithTwoElements()
    public
  {
    TransferSpec[] memory specs = new TransferSpec[](2);
    specs[0] = _defaultTransferSpec(1_000e6);
    specs[1] = _defaultTransferSpec(1_000e6);

    bytes memory intent = _encodeBurnIntentSet(specs);
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.InvalidElementCount.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidElementCount_emptyBurnIntentSet() public {
    bytes memory intent = _encodeBurnIntentSet(new TransferSpec[](0));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.InvalidElementCount.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_BurnIntentExceedsBalance_aboveSwept() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(SWEPT + 1));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.BurnIntentExceedsBalance.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_BurnIntentExceedsBalance_nothingSwept() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1));
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    hub.setAccounting(SUPPLIED, SUPPLIED, 0);

    vm.expectRevert(ILiquidityBufferController.BurnIntentExceedsBalance.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_BurnIntentExceedsBalance_valuePlusFeeAboveSwept()
    public
  {
    _setMaxFee(FEE);

    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(SWEPT), 1);
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.BurnIntentExceedsBalance.selector);
    controller.isValidSignature(digest, signature);
  }

  /// @dev {replenishBuffer} charges the configured fee, so an intent signed with a lower fee must
  /// still leave room for it, or its attestation could never be consumed
  function test_isValidSignature_revertsWith_BurnIntentExceedsBalance_intentFeeBelowMaxFee()
    public
  {
    _setMaxFee(FEE);

    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(SWEPT - FEE + 1), 0);
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.BurnIntentExceedsBalance.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_MaxFeeExceeded_defaultMaxFeeIsZero() public {
    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6), 1);
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.MaxFeeExceeded.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_MaxFeeExceeded_aboveConfiguredMaxFee() public {
    _setMaxFee(FEE);

    bytes memory intent = _encodeBurnIntent(_defaultTransferSpec(1_000e6), FEE + 1);
    (bytes32 digest, bytes memory signature) = _signBurnIntent(keeperPrivateKey, intent);

    vm.expectRevert(ILiquidityBufferController.MaxFeeExceeded.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidAmount_zeroValue() public {
    TransferSpec memory spec = _defaultTransferSpec(0);

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidAmount.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidHookData() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.hookData = hex'01';

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidHookData.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidTransferSpecVersion() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.version = 2;

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(abi.encodeWithSelector(TransferSpecLib.InvalidTransferSpecVersion.selector, 2));
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidDomain() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceDomain = 1;
    spec.destinationDomain = 1;

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidDomain.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidSourceContract() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceContract = _toBytes32(makeAddr('otherWallet'));

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidSourceContract.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidDestinationContract() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationContract = _toBytes32(makeAddr('otherMinter'));

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidDestinationContract.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_CrossChainTransferNotAllowed() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationDomain = 1;

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.CrossChainTransferNotAllowed.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidSourceToken() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceToken = _toBytes32(makeAddr('otherToken'));

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidSourceToken.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidDestinationToken() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationToken = _toBytes32(makeAddr('otherToken'));

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidDestinationToken.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidDepositor() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceDepositor = _toBytes32(alice);

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidDepositor.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidRecipient() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationRecipient = _toBytes32(alice);

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidRecipient.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidSigner() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceSigner = _toBytes32(keeper);

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidSigner.selector);
    controller.isValidSignature(digest, signature);
  }

  function test_isValidSignature_revertsWith_InvalidDestinationCaller() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationCaller = bytes32(0);

    (bytes32 digest, bytes memory signature) = _signBurnIntent(
      keeperPrivateKey,
      _encodeBurnIntent(spec)
    );

    vm.expectRevert(ILiquidityBufferController.InvalidDestinationCaller.selector);
    controller.isValidSignature(digest, signature);
  }
}
