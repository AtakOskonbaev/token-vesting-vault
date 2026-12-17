// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

interface ITokenReceiver {
    function onTokenReceived(address from, uint256 amount) external;
}

/// @notice ERC-777-like token: after every transfer it calls `onTokenReceived` on a contract recipient.
///         Used to simulate re-entrancy attacks. Test-only.
contract CallbackToken is ERC20 {
    constructor() ERC20("Callback Token", "CBT") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (from != address(0) && to.code.length > 0) {
            // the hook is optional: contracts without it simply make this call fail, which we ignore
            try ITokenReceiver(to).onTokenReceived(from, value) {} catch {}
        }
    }
}
