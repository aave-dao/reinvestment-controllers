// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {LiquidityBufferControllerTestBase} from '../LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerReplenishBufferGasTest is LiquidityBufferControllerTestBase {
  uint256 internal constant SWEPT = 400_000e6;

  function setUp() public override {
    super.setUp();
    _sweepExcess(SWEPT);
  }

  function test_replenishBuffer() public {
    uint256 amount = SWEPT / 2;
    bytes memory attestation = _encodeAttestation(_defaultTransferSpec(amount));

    vm.prank(keeper);
    controller.replenishBuffer(amount, attestation, hex'1234');
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'replenishBuffer: partial');

    assertEq(controller.getSweptAmount(), SWEPT - amount);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEPT + amount);
    assertEq(usdc.balanceOf(address(controller)), 0);
  }

  function test_replenishBuffer_fullSweptBalance() public {
    bytes memory attestation = _encodeAttestation(_defaultTransferSpec(SWEPT));

    vm.prank(keeper);
    controller.replenishBuffer(SWEPT, attestation, hex'1234');
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'replenishBuffer: full');

    assertEq(controller.getSweptAmount(), 0);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED);
    assertEq(usdc.balanceOf(address(controller)), 0);
  }

  function test_replenishBuffer_withFee() public {
    uint256 amount = SWEPT / 2;
    uint256 fee = 1e6;
    _setMaxFee(fee);
    minter.setNextFee(fee);
    usdc.mint(keeper, fee);
    vm.prank(keeper);
    usdc.approve(address(controller), fee);
    bytes memory attestation = _encodeAttestation(_defaultTransferSpec(amount));

    vm.prank(keeper);
    controller.replenishBuffer(amount, attestation, hex'1234');
    vm.snapshotGasLastFrame('LiquidityBufferController.Operations', 'replenishBuffer: with fee');

    assertEq(controller.getSweptAmount(), SWEPT - amount - fee);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEPT + amount + fee);
    assertEq(usdc.balanceOf(keeper), 0);
    assertEq(usdc.balanceOf(address(controller)), 0);
  }
}
