// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {VestingVault} from "../../src/VestingVault.sol";
import {MockERC20} from "../mocks/MockERC20.sol";

/// @dev Random sequences of create / release / revoke / time travel.
contract VaultHandler is Test {
    VestingVault internal vault;
    MockERC20 internal token;
    address internal owner;
    address[3] internal bens = [address(0xA11CE), address(0xB0B), address(0xCA401)];

    constructor(VestingVault v, MockERC20 t, address owner_) {
        vault = v;
        token = t;
        owner = owner_;
    }

    function create(uint256 amount, uint256 cliff, uint256 duration, uint256 benSeed, bool revocable) external {
        uint256 free = token.balanceOf(address(vault)) - vault.totalAllocated();
        if (free == 0) return;
        amount = bound(amount, 1, free);
        duration = bound(duration, 1, 1000 days);
        cliff = bound(cliff, 0, duration);
        vm.prank(owner);
        vault.createSchedule(bens[benSeed % 3], amount, uint64(block.timestamp), uint64(cliff), uint64(duration), revocable);
    }

    function release(uint256 idSeed) external {
        uint256 n = vault.scheduleCount();
        if (n == 0) return;
        uint256 id = bound(idSeed, 1, n);
        if (vault.releasable(id) == 0) return;
        vault.release(id);
    }

    function revoke(uint256 idSeed) external {
        uint256 n = vault.scheduleCount();
        if (n == 0) return;
        uint256 id = bound(idSeed, 1, n);
        (,,,,,,, bool revocable, bool revoked) = vault.schedules(id);
        if (!revocable || revoked) return;
        vm.prank(owner);
        vault.revoke(id);
    }

    function warp(uint256 dt) external {
        vm.warp(block.timestamp + bound(dt, 0, 100 days));
    }
}

contract VestingInvariantTest is Test {
    VestingVault internal vault;
    MockERC20 internal token;
    VaultHandler internal handler;

    function setUp() public {
        token = new MockERC20("Project Token", "PRJ");
        vault = new VestingVault(IERC20(address(token)));
        token.mint(address(vault), 1_000_000_000e18);
        handler = new VaultHandler(vault, token, address(this));
        targetContract(address(handler));
    }

    /// The vault can always pay everything it has promised.
    function invariant_BalanceCoversAllocated() public view {
        assertGe(token.balanceOf(address(vault)), vault.totalAllocated());
    }

    /// totalAllocated equals the sum of what every schedule still owes.
    function invariant_TotalAllocatedMatchesSchedules() public view {
        uint256 n = vault.scheduleCount();
        uint256 owed;
        for (uint256 id = 1; id <= n; id++) {
            (, uint256 total, uint256 released,,,,,, bool revoked) = vault.schedules(id);
            uint256 cap = revoked ? vault.vestedAmount(id) : total;
            owed += cap - released;
        }
        assertEq(owed, vault.totalAllocated());
    }
}
