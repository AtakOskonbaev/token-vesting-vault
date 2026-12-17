// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title VestingVault — token vesting with cliff, linear unlock and revocation
/// @notice One vault holds tokens for many beneficiaries. The owner (e.g. the project team)
///         creates schedules; beneficiaries (team, investors, advisors) receive tokens over time.
contract VestingVault is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ============================================================
    //  PROVIDED PART (identical to the student starter file)
    // ============================================================
    struct Schedule {
        address beneficiary;
        uint256 total;      // total tokens promised
        uint256 released;   // tokens already paid out
        uint64 start;       // unix time when vesting starts
        uint64 cliff;       // seconds after `start` before ANY token vests
        uint64 duration;    // seconds after `start` when 100% is vested
        uint64 revokedAt;   // 0 while not revoked
        bool revocable;
        bool revoked;
    }

    IERC20 public immutable token;
    uint256 public scheduleCount;                       // ids start from 1
    uint256 public totalAllocated;                      // tokens promised to beneficiaries and not yet paid out
    mapping(uint256 => Schedule) public schedules;
    mapping(address => uint256[]) private _schedulesOf;

    event ScheduleCreated(uint256 indexed id, address indexed beneficiary, uint256 amount, uint64 start, uint64 cliff, uint64 duration, bool revocable);
    event Released(uint256 indexed id, address indexed beneficiary, uint256 amount);
    event Revoked(uint256 indexed id, uint256 returnedToOwner);
    event ScheduleTransferred(uint256 indexed id, address indexed from, address indexed to);

    constructor(IERC20 token_) Ownable(msg.sender) {
        require(address(token_) != address(0), "zero token");
        token = token_;
    }

    // ============================================================
    //  IMPLEMENTATION
    // ============================================================

    /// @notice Creates a vesting schedule funded from tokens already sitting in the vault.
    /// @dev The vault must hold at least `amount` tokens that are not yet promised to anyone.
    /// @param beneficiary Address that will receive the tokens.
    /// @param amount Total number of tokens to vest.
    /// @param start Unix time when vesting starts (may be in the past).
    /// @param cliff Seconds after `start` before anything vests (must be <= duration).
    /// @param duration Seconds after `start` until 100% is vested (must be > 0).
    /// @param revocable Whether the owner may later revoke the unvested part.
    /// @return id The id of the new schedule (ids start at 1).
    function createSchedule(
        address beneficiary,
        uint256 amount,
        uint64 start,
        uint64 cliff,
        uint64 duration,
        bool revocable
    ) external onlyOwner returns (uint256 id) {
        require(beneficiary != address(0), "zero beneficiary");
        require(amount > 0, "zero amount");
        require(duration > 0, "zero duration");
        require(cliff <= duration, "cliff > duration");
        uint256 balance = token.balanceOf(address(this));
        require(balance >= totalAllocated && balance - totalAllocated >= amount, "insufficient unallocated tokens");

        id = ++scheduleCount;
        schedules[id] = Schedule({
            beneficiary: beneficiary,
            total: amount,
            released: 0,
            start: start,
            cliff: cliff,
            duration: duration,
            revokedAt: 0,
            revocable: revocable,
            revoked: false
        });
        _schedulesOf[beneficiary].push(id);
        totalAllocated += amount;

        emit ScheduleCreated(id, beneficiary, amount, start, cliff, duration, revocable);
    }

    /// @notice Amount vested so far (frozen at the revocation time if the schedule was revoked).
    /// @param id Schedule id. Reverts if unknown.
    /// @return The number of tokens vested since `start`, including already released ones.
    function vestedAmount(uint256 id) public view returns (uint256) {
        return _vested(_schedule(id));
    }

    /// @notice Amount the beneficiary can claim right now.
    /// @param id Schedule id. Reverts if unknown.
    /// @return vestedAmount(id) minus what was already released.
    function releasable(uint256 id) public view returns (uint256) {
        Schedule storage s = _schedule(id);
        return _vested(s) - s.released;
    }

    /// @notice Pays out everything releasable to the schedule's beneficiary. Anyone may call it.
    /// @dev Checks -> Effects -> Interactions + nonReentrant: state is updated before the transfer.
    /// @param id Schedule id.
    function release(uint256 id) external nonReentrant {
        Schedule storage s = _schedule(id);
        uint256 amount = _vested(s) - s.released;
        require(amount > 0, "nothing to release");

        // effects
        s.released += amount;
        totalAllocated -= amount;
        address beneficiary = s.beneficiary;
        emit Released(id, beneficiary, amount);

        // interaction
        token.safeTransfer(beneficiary, amount);
    }

    /// @notice Revokes a revocable schedule: the unvested part goes back to the owner right away,
    ///         the vested part stays claimable by the beneficiary. Vesting is frozen afterwards.
    /// @param id Schedule id.
    function revoke(uint256 id) external onlyOwner nonReentrant {
        Schedule storage s = _schedule(id);
        require(s.revocable, "not revocable");
        require(!s.revoked, "already revoked");

        uint256 unvested = s.total - _vested(s); // computed with block.timestamp, before freezing

        // effects
        s.revoked = true;
        s.revokedAt = uint64(block.timestamp);
        totalAllocated -= unvested;
        emit Revoked(id, unvested);

        // interaction
        if (unvested > 0) {
            token.safeTransfer(owner(), unvested);
        }
    }

    /// @notice Sends tokens that are not promised to anyone (balance - totalAllocated) to `to`.
    /// @param to Recipient of the surplus.
    /// @return amount The amount sent.
    function withdrawUnallocated(address to) external onlyOwner nonReentrant returns (uint256 amount) {
        require(to != address(0), "zero address");
        uint256 balance = token.balanceOf(address(this));
        require(balance > totalAllocated, "nothing to withdraw");
        amount = balance - totalAllocated;
        token.safeTransfer(to, amount);
    }

    /// @notice Ids of the schedules currently owned by `beneficiary`.
    /// @param beneficiary The address to look up.
    /// @return The list of schedule ids.
    function schedulesOf(address beneficiary) external view returns (uint256[] memory) {
        return _schedulesOf[beneficiary];
    }

    /// @notice Moves a schedule to a new beneficiary address. Only the current beneficiary may call it.
    /// @dev Already released tokens stay recorded in the schedule.
    /// @param id Schedule id.
    /// @param newBeneficiary The new owner of the schedule (non-zero).
    function transferSchedule(uint256 id, address newBeneficiary) external {
        Schedule storage s = _schedule(id);
        address old = s.beneficiary;
        require(msg.sender == old, "not beneficiary");
        require(newBeneficiary != address(0), "zero beneficiary");

        _removeId(_schedulesOf[old], id);
        _schedulesOf[newBeneficiary].push(id);
        s.beneficiary = newBeneficiary;

        emit ScheduleTransferred(id, old, newBeneficiary);
    }

    // ------------------------------------------------------------
    // internal helpers
    // ------------------------------------------------------------

    /// @dev Returns the schedule or reverts for an unknown id.
    function _schedule(uint256 id) internal view returns (Schedule storage) {
        require(id != 0 && id <= scheduleCount, "unknown schedule");
        return schedules[id];
    }

    /// @dev The vesting formula. Time is counted from `start` (the cliff does NOT shift it).
    function _vested(Schedule storage s) internal view returns (uint256) {
        uint256 t = s.revoked ? s.revokedAt : block.timestamp;
        uint256 start = s.start;
        if (t < start + s.cliff) return 0;
        if (t >= start + s.duration) return s.total;
        return (s.total * (t - start)) / s.duration; // multiply first, then divide
    }

    /// @dev Swap-and-pop removal of `id` from `list` (order is not preserved).
    function _removeId(uint256[] storage list, uint256 id) private {
        uint256 len = list.length;
        for (uint256 i = 0; i < len; i++) {
            if (list[i] == id) {
                list[i] = list[len - 1];
                list.pop();
                return;
            }
        }
    }
}
