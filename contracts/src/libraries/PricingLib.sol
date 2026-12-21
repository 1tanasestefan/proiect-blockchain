// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// Pure price calculations shared by EventTicket and TicketMarketplace.
/// Percentages are expressed in basis points (1 bp = 0.01%, 10,000 bp = 100%).
/// All functions are `internal`, so the compiler inlines them in the calling
/// contracts (no separate deployment, no DELEGATECALL).
library PricingLib {
    uint256 internal constant BPS_DENOMINATOR = 10_000;

    /// Maximum price at which a ticket may be resold (anti-scalping):
    /// the face value plus at most `markupBps` of it.
    function maxResalePrice(uint256 faceValue, uint16 markupBps) internal pure returns (uint256) {
        return faceValue + (faceValue * markupBps) / BPS_DENOMINATOR;
    }

    /// Fee of `feeBps` taken from `amount`.
    function fee(uint256 amount, uint16 feeBps) internal pure returns (uint256) {
        return (amount * feeBps) / BPS_DENOMINATOR;
    }
}
