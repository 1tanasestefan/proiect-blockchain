// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// The function of EventFactory used by TicketMarketplace to accept only
/// ticket contracts created by the platform.
interface IEventFactory {
    function isEvent(address eventTicket) external view returns (bool);
}
