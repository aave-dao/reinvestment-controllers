// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IAccessControl} from '@openzeppelin/contracts/access/IAccessControl.sol';
import {PausableUpgradeable} from '@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol';
import {TransferSpec} from '@circle-gateway/src/lib/TransferSpec.sol';
import {TransferSpecLib} from '@circle-gateway/src/lib/TransferSpecLib.sol';

import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {MockHub} from './mocks/MockHub.sol';
import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerReplenishBufferTest is LiquidityBufferControllerTestBase {
  uint256 internal constant SWEPT = 400_000e6;

  function setUp() public override {
    super.setUp();

    _sweepExcess(SWEPT);
  }

  function test_replenishBuffer() public {
    uint256 amount = SWEPT / 2;
    bytes memory attestation = _encodeAttestation(_defaultTransferSpec(amount));
    bytes memory signature = hex'1234';

    vm.expectEmit(address(hub));
    emit MockHub.Reclaim(assetId, address(controller), amount);
    vm.expectEmit(address(controller));
    emit ILiquidityBufferController.BufferReplenished(amount, MAX_FEE);

    vm.prank(keeper);
    controller.replenishBuffer(amount, attestation, signature);

    assertEq(hub.getAssetSwept(assetId), SWEPT - amount);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEPT + amount);
    assertEq(usdc.balanceOf(address(hub)), SUPPLIED - SWEPT + amount);
    assertEq(usdc.balanceOf(address(controller)), 0);
    assertEq(usdc.balanceOf(address(wallet)), SWEPT - amount);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), SWEPT - amount);
    assertEq(controller.getSweptAmount(), SWEPT - amount);
  }

  function test_replenishBuffer(uint256 amount) public {
    amount = bound(amount, 1, SWEPT);

    vm.prank(keeper);
    controller.replenishBuffer(amount, _encodeAttestation(_defaultTransferSpec(amount)), hex'1234');

    assertEq(controller.getSweptAmount(), SWEPT - amount);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEPT + amount);
    assertEq(usdc.balanceOf(address(controller)), 0);
  }

  function test_replenishBuffer_fullSweptBalance() public {
    vm.prank(keeper);
    controller.replenishBuffer(SWEPT, _encodeAttestation(_defaultTransferSpec(SWEPT)), hex'1234');

    assertEq(controller.getSweptAmount(), 0);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED);
    assertEq(usdc.balanceOf(address(hub)), SUPPLIED);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), 0);
  }

  function test_replenishBuffer_byAdmin() public {
    vm.prank(admin);
    controller.replenishBuffer(
      1_000e6,
      _encodeAttestation(_defaultTransferSpec(1_000e6)),
      hex'1234'
    );

    assertEq(controller.getSweptAmount(), SWEPT - 1_000e6);
  }

  function test_replenishBuffer_restoresSweepableHeadroom() public {
    uint256 sweepableBefore = controller.getSweepableExcess();

    vm.prank(keeper);
    controller.replenishBuffer(
      1_000e6,
      _encodeAttestation(_defaultTransferSpec(1_000e6)),
      hex'1234'
    );

    assertEq(controller.getSweepableExcess(), sweepableBefore + 1_000e6);
  }

  function test_replenishBuffer_isNotSubjectToSweepMinDelay() public {
    vm.prank(keeper);
    controller.replenishBuffer(
      1_000e6,
      _encodeAttestation(_defaultTransferSpec(1_000e6)),
      hex'1234'
    );

    vm.prank(keeper);
    controller.replenishBuffer(
      1_000e6,
      _encodeAttestation(_defaultTransferSpec(1_000e6)),
      hex'1234'
    );

    assertEq(controller.getSweptAmount(), SWEPT - 2_000e6);
  }

  function test_replenishBuffer_forwardsPayloadAndSignatureToMinter() public {
    bytes memory attestation = _encodeAttestation(_defaultTransferSpec(1_000e6));
    bytes memory signature = hex'deadbeef';

    vm.expectCall(address(minter), abi.encodeCall(minter.gatewayMint, (attestation, signature)));

    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, attestation, signature);
  }

  function test_replenishBuffer_revertsWith_AccessControlUnauthorizedAccount() public {
    bytes32 keeperRole = controller.KEEPER_ROLE();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        alice,
        keeperRole
      )
    );
    vm.prank(alice);
    controller.replenishBuffer(
      1_000e6,
      _encodeAttestation(_defaultTransferSpec(1_000e6)),
      hex'1234'
    );
  }

  function test_replenishBuffer_revertsWith_EnforcedPause() public {
    bytes memory attestation = _encodeAttestation(_defaultTransferSpec(1_000e6));

    vm.prank(pauser);
    controller.pause();

    vm.expectRevert(PausableUpgradeable.EnforcedPause.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, attestation, hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidAmount() public {
    vm.expectRevert(ILiquidityBufferController.InvalidAmount.selector);
    vm.prank(keeper);
    controller.replenishBuffer(0, _encodeAttestation(_defaultTransferSpec(0)), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InsufficientLiquidity_aboveSweptBalance() public {
    bytes memory attestation = _encodeAttestation(_defaultTransferSpec(SWEPT + 1));

    vm.expectRevert(ILiquidityBufferController.InsufficientLiquidity.selector);
    vm.prank(keeper);
    controller.replenishBuffer(SWEPT + 1, attestation, hex'1234');
  }

  function test_replenishBuffer_revertsWith_InsufficientLiquidity_beforeAttestationChecks() public {
    TransferSpec memory spec = _defaultTransferSpec(SWEPT + 1);
    spec.sourceToken = _toBytes32(makeAddr('otherToken'));

    vm.expectRevert(ILiquidityBufferController.InsufficientLiquidity.selector);
    vm.prank(keeper);
    controller.replenishBuffer(SWEPT + 1, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidElementCount_attestationSetWithTwoElements()
    public
  {
    TransferSpec[] memory specs = new TransferSpec[](2);
    specs[0] = _defaultTransferSpec(1_000e6);
    specs[1] = _defaultTransferSpec(1_000e6);

    vm.expectRevert(ILiquidityBufferController.InvalidElementCount.selector);
    vm.prank(keeper);
    controller.replenishBuffer(2_000e6, _encodeAttestationSet(specs), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidElementCount_emptyAttestationSet() public {
    vm.expectRevert(ILiquidityBufferController.InvalidElementCount.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestationSet(new TransferSpec[](0)), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidMintAmount_attestationValueBelowAmount() public {
    vm.expectRevert(ILiquidityBufferController.InvalidMintAmount.selector);
    vm.prank(keeper);
    controller.replenishBuffer(
      2_000e6,
      _encodeAttestation(_defaultTransferSpec(1_000e6)),
      hex'1234'
    );
  }

  function test_replenishBuffer_revertsWith_InvalidMintAmount_attestationValueAboveAmount() public {
    vm.expectRevert(ILiquidityBufferController.InvalidMintAmount.selector);
    vm.prank(keeper);
    controller.replenishBuffer(
      1_000e6,
      _encodeAttestation(_defaultTransferSpec(2_000e6)),
      hex'1234'
    );
  }

  function test_replenishBuffer_revertsWith_InvalidHookData() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.hookData = hex'01';

    vm.expectRevert(ILiquidityBufferController.InvalidHookData.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidTransferSpecVersion() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.version = 2;

    vm.expectRevert(abi.encodeWithSelector(TransferSpecLib.InvalidTransferSpecVersion.selector, 2));
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidDomain() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceDomain = 1;
    spec.destinationDomain = 1;

    vm.expectRevert(ILiquidityBufferController.InvalidDomain.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidSourceContract() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceContract = _toBytes32(makeAddr('otherWallet'));

    vm.expectRevert(ILiquidityBufferController.InvalidSourceContract.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidDestinationContract() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationContract = _toBytes32(makeAddr('otherMinter'));

    vm.expectRevert(ILiquidityBufferController.InvalidDestinationContract.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_CrossChainTransferNotAllowed() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationDomain = 1;

    vm.expectRevert(ILiquidityBufferController.CrossChainTransferNotAllowed.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidSourceToken() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceToken = _toBytes32(makeAddr('otherToken'));

    vm.expectRevert(ILiquidityBufferController.InvalidSourceToken.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidDestinationToken() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationToken = _toBytes32(makeAddr('otherToken'));

    vm.expectRevert(ILiquidityBufferController.InvalidDestinationToken.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidDepositor() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceDepositor = _toBytes32(alice);

    vm.expectRevert(ILiquidityBufferController.InvalidDepositor.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidRecipient() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationRecipient = _toBytes32(alice);

    vm.expectRevert(ILiquidityBufferController.InvalidRecipient.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidSigner() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.sourceSigner = _toBytes32(keeper);

    vm.expectRevert(ILiquidityBufferController.InvalidSigner.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }

  function test_replenishBuffer_revertsWith_InvalidDestinationCaller() public {
    TransferSpec memory spec = _defaultTransferSpec(1_000e6);
    spec.destinationCaller = bytes32(0);

    vm.expectRevert(ILiquidityBufferController.InvalidDestinationCaller.selector);
    vm.prank(keeper);
    controller.replenishBuffer(1_000e6, _encodeAttestation(spec), hex'1234');
  }
}
