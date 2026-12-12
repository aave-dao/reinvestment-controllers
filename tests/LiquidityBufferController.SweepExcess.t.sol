// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {IAccessControl} from '@openzeppelin/contracts/access/IAccessControl.sol';
import {PausableUpgradeable} from '@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol';

import {ILiquidityBufferController} from '../src/interfaces/ILiquidityBufferController.sol';

import {MockHub} from './mocks/MockHub.sol';
import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerSweepExcessTest is LiquidityBufferControllerTestBase {
  function test_sweepExcess() public {
    vm.expectEmit(address(hub));
    emit MockHub.Sweep(assetId, address(controller), SWEEPABLE);
    vm.expectEmit(address(controller));
    emit ILiquidityBufferController.ExcessSwept(SWEEPABLE);

    vm.prank(keeper);
    controller.sweepExcess(SWEEPABLE);

    assertEq(hub.getAssetSwept(assetId), SWEEPABLE);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - SWEEPABLE);
    assertEq(hub.getAddedAssets(assetId), SUPPLIED);
    assertEq(usdc.balanceOf(address(hub)), SUPPLIED - SWEEPABLE);
    assertEq(usdc.balanceOf(address(wallet)), SWEEPABLE);
    assertEq(usdc.balanceOf(address(controller)), 0);
    assertEq(usdc.allowance(address(controller), address(wallet)), 0);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), SWEEPABLE);
    assertEq(wallet.withdrawingBalance(address(usdc), address(controller)), 0);
    assertEq(controller.getSweptAmount(), SWEEPABLE);
    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_sweepExcess(uint256 amount) public {
    amount = bound(amount, 1, SWEEPABLE);

    vm.prank(keeper);
    controller.sweepExcess(amount);

    assertEq(controller.getSweptAmount(), amount);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - amount);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), amount);
    assertEq(usdc.balanceOf(address(controller)), 0);
  }

  function test_sweepExcess_byAdmin() public {
    vm.prank(admin);
    controller.sweepExcess(1_000e6);

    assertEq(controller.getSweptAmount(), 1_000e6);
  }

  function test_sweepExcess_partialAmountLeavesRemainingHeadroom() public {
    vm.prank(keeper);
    controller.sweepExcess(SWEEPABLE / 4);

    assertEq(controller.getSweepableExcess(), SWEEPABLE - SWEEPABLE / 4);
  }

  function test_sweepExcess_leavesLiquidBufferUntouchedWhenTheLiquidBufferIsTheBindingLimit()
    public
  {
    vm.prank(admin);
    controller.setExposureCapBps(PERCENTAGE_FACTOR - 1);

    uint256 sweepable = controller.getSweepableExcess();

    vm.prank(keeper);
    controller.sweepExcess(sweepable);

    assertEq(sweepable, SUPPLIED - BUFFER);
    assertEq(hub.getAssetLiquidity(assetId), BUFFER);
  }

  function test_sweepExcess_afterMinDelayElapses() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.warp(block.timestamp + SWEEP_MIN_DELAY + 1);

    vm.prank(keeper);
    controller.sweepExcess(2_000e6);

    assertEq(controller.getSweptAmount(), 3_000e6);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), 3_000e6);
  }

  function test_sweepExcess_atExactMinDelayExpiry() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.warp(block.timestamp + SWEEP_MIN_DELAY);

    vm.prank(keeper);
    controller.sweepExcess(2_000e6);

    assertEq(controller.getSweptAmount(), 3_000e6);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), 3_000e6);
  }

  function test_sweepExcess_afterAnyElapsedMinDelay(uint256 elapsed) public {
    elapsed = bound(elapsed, SWEEP_MIN_DELAY, 365 days);

    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.warp(block.timestamp + elapsed);

    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    assertEq(controller.getSweptAmount(), 2_000e6);
  }

  function test_sweepExcess_revertsWith_AccessControlUnauthorizedAccount() public {
    bytes32 keeperRole = controller.KEEPER_ROLE();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        alice,
        keeperRole
      )
    );
    vm.prank(alice);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_AccessControlUnauthorizedAccount_pauserIsNotKeeper()
    public
  {
    bytes32 keeperRole = controller.KEEPER_ROLE();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        pauser,
        keeperRole
      )
    );
    vm.prank(pauser);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_AccessControlUnauthorizedAccount_afterRoleRevoked() public {
    bytes32 keeperRole = controller.KEEPER_ROLE();

    vm.prank(admin);
    controller.revokeRole(keeperRole, keeper);

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        keeper,
        keeperRole
      )
    );
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_AccessControlUnauthorizedAccount_beforeEnforcedPause()
    public
  {
    bytes32 keeperRole = controller.KEEPER_ROLE();

    vm.prank(pauser);
    controller.pause();

    vm.expectRevert(
      abi.encodeWithSelector(
        IAccessControl.AccessControlUnauthorizedAccount.selector,
        alice,
        keeperRole
      )
    );
    vm.prank(alice);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_EnforcedPause() public {
    vm.prank(pauser);
    controller.pause();

    vm.expectRevert(PausableUpgradeable.EnforcedPause.selector);
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_EnforcedPause_beforeInvalidAmount() public {
    vm.prank(pauser);
    controller.pause();

    vm.expectRevert(PausableUpgradeable.EnforcedPause.selector);
    vm.prank(keeper);
    controller.sweepExcess(0);
  }

  function test_sweepExcess_revertsWith_SweepMinDelayNotElapsed_beforeExpiry() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.expectRevert(ILiquidityBufferController.SweepMinDelayNotElapsed.selector);
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_SweepMinDelayNotElapsed_oneSecondBeforeExpiry() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.warp(block.timestamp + SWEEP_MIN_DELAY - 1);

    vm.expectRevert(ILiquidityBufferController.SweepMinDelayNotElapsed.selector);
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_SweepMinDelayNotElapsed_beforeInvalidAmount() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.expectRevert(ILiquidityBufferController.SweepMinDelayNotElapsed.selector);
    vm.prank(keeper);
    controller.sweepExcess(0);
  }

  function test_sweepExcess_revertsWith_SweepMinDelayNotElapsed_afterMinDelayIsExtended() public {
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);

    vm.prank(admin);
    controller.setSweepMinDelay(30 days);

    vm.warp(block.timestamp + SWEEP_MIN_DELAY + 1);

    vm.expectRevert(ILiquidityBufferController.SweepMinDelayNotElapsed.selector);
    vm.prank(keeper);
    controller.sweepExcess(1_000e6);
  }

  function test_sweepExcess_revertsWith_InvalidAmount() public {
    vm.expectRevert(ILiquidityBufferController.InvalidAmount.selector);
    vm.prank(keeper);
    controller.sweepExcess(0);
  }

  function test_sweepExcess_revertsWith_ExposureCapExceeded_aboveSweepable() public {
    vm.expectRevert(ILiquidityBufferController.ExposureCapExceeded.selector);
    vm.prank(keeper);
    controller.sweepExcess(SWEEPABLE + 1);
  }

  function test_sweepExcess_revertsWith_ExposureCapExceeded_exposureCapAbsIsZero() public {
    vm.prank(admin);
    controller.setExposureCapAbs(0);

    vm.expectRevert(ILiquidityBufferController.ExposureCapExceeded.selector);
    vm.prank(keeper);
    controller.sweepExcess(1);
  }

  function test_sweepExcess_revertsWith_ExposureCapExceeded_idleAtLiquidBuffer() public {
    hub.setAccounting(SUPPLIED, BUFFER, 0);

    vm.expectRevert(ILiquidityBufferController.ExposureCapExceeded.selector);
    vm.prank(keeper);
    controller.sweepExcess(1);
  }

  function test_sweepExcess_revertsWith_ExposureCapExceeded_capRoomExhausted() public {
    vm.prank(keeper);
    controller.sweepExcess(SWEEPABLE);

    vm.warp(block.timestamp + SWEEP_MIN_DELAY + 1);

    vm.expectRevert(ILiquidityBufferController.ExposureCapExceeded.selector);
    vm.prank(keeper);
    controller.sweepExcess(1);
  }

  function test_sweepExcess_sandwichExceedsBpsCap() public {
    // At SUPPLIED the BPS cap is the binding limit; abs is set above it so it only
    // binds once supply is inflated.
    uint256 bpsCap = SWEEPABLE; // BPS-bound at base supply per the fixture
    uint256 absCap = 900_000e6;

    vm.prank(admin);
    controller.setExposureCapAbs(absCap);

    assertEq(controller.getSweepableExcess(), bpsCap);

    uint256 sandwich = SUPPLIED * 10;
    hub.add(sandwich);

    assertEq(controller.getSweepableExcess(), absCap);

    vm.prank(keeper);
    controller.sweepExcess(absCap);

    hub.remove(sandwich);

    assertEq(hub.getAddedAssets(assetId), SUPPLIED);
    assertEq(hub.getAssetLiquidity(assetId), SUPPLIED - absCap);
    assertEq(usdc.balanceOf(address(hub)), SUPPLIED - absCap);
    assertEq(hub.getAssetSwept(assetId), absCap);
    assertGt(hub.getAssetSwept(assetId), bpsCap);
    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_sweepExcess_sandwichLocksAttackerFundsWhenSweepExceedsSupply() public {
    // Abs cap above the base supply: a sweep at the cap must draw on the sandwiched
    // deposit itself, since base supply alone cannot cover it.
    uint256 absCap = 1_600_000e6;

    vm.prank(admin);
    controller.setExposureCapAbs(absCap);

    assertGt(absCap, SUPPLIED);

    // Front-run: inflate supply so the cap becomes reachable.
    uint256 sandwich = SUPPLIED * 10;
    hub.add(sandwich);

    vm.prank(keeper);
    controller.sweepExcess(absCap);

    // Back-run: the attacker cannot recover the full deposit. The keeper swept part of
    // it into the Gateway, and that portion stays locked as exposure until replenished.
    uint256 liquid = hub.getAssetLiquidity(assetId);
    uint256 locked = absCap - SUPPLIED;

    assertEq(liquid, SUPPLIED + sandwich - absCap);
    assertEq(sandwich - liquid, locked);

    vm.expectRevert(abi.encodeWithSelector(MockHub.InsufficientLiquidity.selector, liquid));
    hub.remove(sandwich);

    hub.remove(liquid);

    assertEq(hub.getAssetLiquidity(assetId), 0);
    assertEq(hub.getAddedAssets(assetId), SUPPLIED + sandwich - liquid);
    assertEq(hub.getAssetSwept(assetId), absCap);
    assertEq(wallet.availableBalance(address(usdc), address(controller)), absCap);
    assertEq(controller.getSweepableExcess(), 0);
  }

  function test_sweepExcess_revertsWith_ExposureCapExceeded_sandwichCannotExceedAbsCap() public {
    uint256 absCap = 400_000e6;

    vm.prank(admin);
    controller.setExposureCapAbs(absCap);

    hub.add(SUPPLIED * 10);

    vm.expectRevert(ILiquidityBufferController.ExposureCapExceeded.selector);
    vm.prank(keeper);
    controller.sweepExcess(absCap + 1);
  }
}
