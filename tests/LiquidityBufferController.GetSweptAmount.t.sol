// SPDX-License-Identifier: LicenseRef-BUSL
pragma solidity 0.8.29;

import {LiquidityBufferControllerTestBase} from './LiquidityBufferController.Base.t.sol';

contract LiquidityBufferControllerGetSweptAmountTest is LiquidityBufferControllerTestBase {
  function test_getSweptAmount() public view {
    assertEq(controller.getSweptAmount(), 0);
  }

  function test_getSweptAmount(uint256 swept) public {
    swept = bound(swept, 0, type(uint96).max);
    hub.setAccounting(SUPPLIED, SUPPLIED, swept);

    assertEq(controller.getSweptAmount(), swept);
  }

  function test_getSweptAmount_tracksTheHubSweptBalance() public {
    vm.prank(keeper);
    controller.sweepExcess(75_000e6);

    assertEq(controller.getSweptAmount(), 75_000e6);
    assertEq(controller.getSweptAmount(), hub.getAssetSwept(assetId));
  }

  function test_getSweptAmount_reducedByReplenish() public {
    vm.prank(keeper);
    controller.sweepExcess(75_000e6);

    vm.prank(keeper);
    controller.replenishBuffer(
      25_000e6,
      _encodeAttestation(_defaultTransferSpec(25_000e6)),
      hex'1234'
    );

    assertEq(controller.getSweptAmount(), 50_000e6);
  }

  function test_getSweptAmount_includesWithdrawingBalance() public {
    vm.prank(keeper);
    controller.sweepExcess(75_000e6);

    vm.prank(pauser);
    controller.pause();

    vm.prank(admin);
    controller.initiateWithdrawal();

    assertEq(wallet.availableBalance(address(usdc), address(controller)), 0);
    assertEq(controller.getSweptAmount(), 75_000e6);
  }

  function test_getSweptAmount_zeroAfterWithdrawalCompletes() public {
    vm.prank(keeper);
    controller.sweepExcess(75_000e6);

    vm.prank(pauser);
    controller.pause();

    vm.prank(admin);
    controller.initiateWithdrawal();

    vm.roll(block.number + WITHDRAWAL_DELAY);

    vm.prank(admin);
    controller.withdraw();

    assertEq(controller.getSweptAmount(), 0);
  }
}
