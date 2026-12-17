// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {VestingVault} from "../src/VestingVault.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {CallbackToken, ITokenReceiver} from "./mocks/CallbackToken.sol";

contract VestingVaultTest is Test {
    VestingVault internal vault;
    MockERC20 internal token;

    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal eve = makeAddr("eve");

    uint64 internal constant START = 1_000_000;
    uint256 internal constant FUNDED = 10_000_000;

    function setUp() public {
        vm.warp(START - 100);
        token = new MockERC20("Project Token", "PRJ");
        vault = new VestingVault(IERC20(address(token)));
        token.mint(address(vault), FUNDED);
    }

    function _create(uint256 amount, uint64 cliff, uint64 duration, bool revocable) internal returns (uint256) {
        return vault.createSchedule(alice, amount, START, cliff, duration, revocable);
    }

    // ------------------------------------------------------------ formula

    function test_VestedAmount_MatchesSpecTable() public {
        uint256 id = _create(1_000_000, 200, 1000, true);

        vm.warp(START - 10);
        assertEq(vault.vestedAmount(id), 0, "before start");
        vm.warp(START + 199);
        assertEq(vault.vestedAmount(id), 0, "inside cliff");
        vm.warp(START + 200);
        assertEq(vault.vestedAmount(id), 200_000, "exactly at cliff");
        vm.warp(START + 500);
        assertEq(vault.vestedAmount(id), 500_000, "middle");
        vm.warp(START + 777);
        assertEq(vault.vestedAmount(id), 777_000, "linear");
        vm.warp(START + 1000);
        assertEq(vault.vestedAmount(id), 1_000_000, "end");
        vm.warp(START + 5000);
        assertEq(vault.vestedAmount(id), 1_000_000, "after end");
    }

    function test_VestedAmount_RoundsDown() public {
        uint256 id = _create(1000, 0, 3, false);
        vm.warp(START + 1);
        assertEq(vault.vestedAmount(id), 333);
        vm.warp(START + 2);
        assertEq(vault.vestedAmount(id), 666);
        vm.warp(START + 3);
        assertEq(vault.vestedAmount(id), 1000);
    }

    function test_VestedAmount_UnknownIdReverts() public {
        vm.expectRevert("unknown schedule");
        vault.vestedAmount(1);
        vm.expectRevert("unknown schedule");
        vault.releasable(0);
    }

    function test_CliffEqualToDuration_IsAllOrNothing() public {
        uint256 id = _create(1000, 100, 100, false);
        vm.warp(START + 99);
        assertEq(vault.vestedAmount(id), 0);
        vm.warp(START + 100);
        assertEq(vault.vestedAmount(id), 1000);
    }

    function test_RetroactiveStart() public {
        vm.warp(START + 500);
        uint256 id = _create(1_000_000, 200, 1000, false); // start is in the past
        assertEq(vault.releasable(id), 500_000);
    }

    // ------------------------------------------------------------ createSchedule validation

    function test_CreateSchedule_StoresEverything() public {
        uint256 id = _create(1000, 10, 100, true);
        assertEq(id, 1);
        assertEq(vault.scheduleCount(), 1);
        assertEq(vault.totalAllocated(), 1000);
        {
            (address ben, uint256 total, uint256 released,,,,,,) = vault.schedules(id);
            assertEq(ben, alice);
            assertEq(total, 1000);
            assertEq(released, 0);
        }
        {
            (,,, uint64 start, uint64 cliff, uint64 duration,,,) = vault.schedules(id);
            assertEq(start, START);
            assertEq(cliff, 10);
            assertEq(duration, 100);
        }
        {
            (,,,,,, uint64 revokedAt, bool revocable, bool revoked) = vault.schedules(id);
            assertEq(revokedAt, 0);
            assertTrue(revocable);
            assertFalse(revoked);
        }
        uint256[] memory ids = vault.schedulesOf(alice);
        assertEq(ids.length, 1);
        assertEq(ids[0], 1);
    }

    function test_CreateSchedule_EmitsEvent() public {
        vm.expectEmit(true, true, false, true, address(vault));
        emit VestingVault.ScheduleCreated(1, alice, 1000, START, 10, 100, true);
        _create(1000, 10, 100, true);
    }

    function test_CreateSchedule_ValidationReverts() public {
        vm.expectRevert("zero beneficiary");
        vault.createSchedule(address(0), 1, START, 0, 10, false);
        vm.expectRevert("zero amount");
        vault.createSchedule(alice, 0, START, 0, 10, false);
        vm.expectRevert("zero duration");
        vault.createSchedule(alice, 1, START, 0, 0, false);
        vm.expectRevert("cliff > duration");
        vault.createSchedule(alice, 1, START, 11, 10, false);
    }

    function test_CannotPromiseMoreThanVaultHolds() public {
        _create(FUNDED, 0, 100, false);
        vm.expectRevert("insufficient unallocated tokens");
        vault.createSchedule(bob, 1, START, 0, 100, false);

        // releasing does not create room: balance and totalAllocated drop together
        vm.warp(START + 50);
        vault.release(1);
        vm.expectRevert("insufficient unallocated tokens");
        vault.createSchedule(bob, 1, START, 0, 100, false);

        // new tokens do create room
        token.mint(address(vault), 5);
        vault.createSchedule(bob, 5, START, 0, 100, false);
    }

    // ------------------------------------------------------------ release

    function test_Release_SeveralTimesSumsToTotal() public {
        uint256 id = _create(1_000_000, 200, 1000, false);
        uint64[5] memory times = [uint64(START + 200), START + 333, START + 777, START + 999, START + 4000];
        for (uint256 i = 0; i < times.length; i++) {
            vm.warp(times[i]);
            vault.release(id);
        }
        assertEq(token.balanceOf(alice), 1_000_000);
        assertEq(vault.totalAllocated(), 0);
        assertEq(vault.releasable(id), 0);
        vm.expectRevert("nothing to release");
        vault.release(id);
    }

    function test_Release_AnyoneCanTrigger_TokensGoToBeneficiary() public {
        uint256 id = _create(1000, 0, 100, false);
        vm.warp(START + 50);
        vm.prank(eve);
        vault.release(id);
        assertEq(token.balanceOf(alice), 500);
        assertEq(token.balanceOf(eve), 0);
    }

    function test_Release_RevertsInsideCliffAndForUnknownId() public {
        uint256 id = _create(1000, 100, 1000, false);
        vm.warp(START + 99);
        vm.expectRevert("nothing to release");
        vault.release(id);
        vm.expectRevert("unknown schedule");
        vault.release(42);
    }

    // ------------------------------------------------------------ revoke

    function test_Revoke_BeforeCliff_ReturnsEverything() public {
        uint256 id = _create(1_000_000, 200, 1000, true);
        vm.warp(START + 100);
        vault.revoke(id);
        assertEq(token.balanceOf(address(this)), 1_000_000);
        assertEq(vault.totalAllocated(), 0);
        vm.warp(START + 10_000);
        assertEq(vault.vestedAmount(id), 0);
        vm.expectRevert("nothing to release");
        vault.release(id);
    }

    function test_Revoke_InTheMiddle_FreezesVesting() public {
        uint256 id = _create(1_000_000, 200, 1000, true);
        vm.warp(START + 500);
        vm.expectEmit(true, false, false, true, address(vault));
        emit VestingVault.Revoked(id, 500_000);
        vault.revoke(id);

        assertEq(token.balanceOf(address(this)), 500_000, "owner gets the unvested part");
        assertEq(vault.totalAllocated(), 500_000, "vested part is still owed");

        vm.warp(START + 10 * 365 days);
        assertEq(vault.vestedAmount(id), 500_000, "frozen");
        vault.release(id);
        assertEq(token.balanceOf(alice), 500_000);
        assertEq(vault.totalAllocated(), 0);
    }

    function test_Revoke_AfterPartialRelease() public {
        uint256 id = _create(1000, 0, 100, true);
        vm.warp(START + 30);
        vault.release(id); // 300
        vm.warp(START + 60);
        vault.revoke(id); // 400 back to owner, 300 more owed to alice
        assertEq(token.balanceOf(address(this)), 400);
        assertEq(vault.releasable(id), 300);
        vault.release(id);
        assertEq(token.balanceOf(alice), 600);
    }

    function test_Revoke_AfterEnd_ReturnsZero() public {
        uint256 id = _create(1000, 0, 100, true);
        vm.warp(START + 200);
        vault.revoke(id);
        assertEq(token.balanceOf(address(this)), 0);
        assertEq(vault.releasable(id), 1000);
    }

    function test_Revoke_NotRevocableOrTwiceReverts() public {
        uint256 fixedId = _create(1000, 0, 100, false);
        vm.expectRevert("not revocable");
        vault.revoke(fixedId);

        uint256 id = _create(1000, 0, 100, true);
        vault.revoke(id);
        vm.expectRevert("already revoked");
        vault.revoke(id);
    }

    // ------------------------------------------------------------ access control

    function test_AccessControl_StrangerCannotUseOwnerFunctions() public {
        uint256 id = _create(1000, 0, 100, true);
        vm.startPrank(eve);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, eve));
        vault.createSchedule(eve, 1, START, 0, 10, false);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, eve));
        vault.revoke(id);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, eve));
        vault.withdrawUnallocated(eve);
        vm.expectRevert("not beneficiary");
        vault.transferSchedule(id, eve);
        vm.stopPrank();
    }

    // ------------------------------------------------------------ housekeeping

    function test_WithdrawUnallocated_OnlySurplus() public {
        _create(FUNDED - 1234, 0, 100, false);
        uint256 sent = vault.withdrawUnallocated(bob);
        assertEq(sent, 1234);
        assertEq(token.balanceOf(bob), 1234);
        assertEq(token.balanceOf(address(vault)), vault.totalAllocated());
        vm.expectRevert("nothing to withdraw");
        vault.withdrawUnallocated(bob);
    }

    // ------------------------------------------------------------ bonus: transferSchedule

    function test_TransferSchedule_MovesOwnershipKeepsHistory() public {
        uint256 id1 = _create(1000, 0, 100, false);
        uint256 id2 = _create(2000, 0, 100, false);
        vm.warp(START + 50);
        vault.release(id1); // 500 to alice

        vm.expectEmit(true, true, true, true, address(vault));
        emit VestingVault.ScheduleTransferred(id1, alice, bob);
        vm.prank(alice);
        vault.transferSchedule(id1, bob);

        uint256[] memory a = vault.schedulesOf(alice);
        uint256[] memory b = vault.schedulesOf(bob);
        assertEq(a.length, 1);
        assertEq(a[0], id2);
        assertEq(b.length, 1);
        assertEq(b[0], id1);

        vm.warp(START + 100);
        vault.release(id1);
        assertEq(token.balanceOf(bob), 500, "only the remainder goes to the new owner");
        assertEq(token.balanceOf(alice), 500);

        vm.prank(bob);
        vm.expectRevert("zero beneficiary");
        vault.transferSchedule(id1, address(0));
    }

    // ------------------------------------------------------------ re-entrancy

    function test_Reentrancy_CallbackTokenCannotDrain() public {
        CallbackToken cbt = new CallbackToken();
        VestingVault v = new VestingVault(IERC20(address(cbt)));
        cbt.mint(address(v), 1_000_000);
        ReentrantBeneficiary attacker = new ReentrantBeneficiary(v);
        uint256 id = v.createSchedule(address(attacker), 1_000_000, START, 0, 1000, false);
        attacker.setId(id);

        vm.warp(START + 500);
        v.release(id);

        assertTrue(attacker.attempted(), "the hook ran");
        assertFalse(attacker.reentrySucceeded(), "re-entry must fail");
        assertEq(cbt.balanceOf(address(attacker)), 500_000);
        assertEq(v.totalAllocated(), 500_000);
    }

    // ------------------------------------------------------------ fuzz

    function testFuzz_VestedNeverExceedsTotalAndNeverDecreases(
        uint256 amount,
        uint64 cliff,
        uint64 duration,
        uint256 t1,
        uint256 t2
    ) public {
        amount = bound(amount, 1, FUNDED);
        duration = uint64(bound(duration, 1, 10 * 365 days));
        cliff = uint64(bound(cliff, 0, duration));
        t1 = bound(t1, 0, START + 20 * 365 days);
        t2 = bound(t2, t1, START + 20 * 365 days);

        uint256 id = vault.createSchedule(alice, amount, START, cliff, duration, false);
        vm.warp(t1);
        uint256 v1 = vault.vestedAmount(id);
        vm.warp(t2);
        uint256 v2 = vault.vestedAmount(id);

        assertLe(v1, amount);
        assertLe(v2, amount);
        assertGe(v2, v1);
    }
}

/// @dev Beneficiary contract that tries to call `release` again while receiving tokens.
contract ReentrantBeneficiary is ITokenReceiver {
    VestingVault public immutable vault;
    uint256 public id;
    bool public attempted;
    bool public reentrySucceeded;

    constructor(VestingVault v) {
        vault = v;
    }

    function setId(uint256 id_) external {
        id = id_;
    }

    function onTokenReceived(address, uint256) external {
        if (attempted) return;
        attempted = true;
        try vault.release(id) {
            reentrySucceeded = true;
        } catch {}
    }
}
