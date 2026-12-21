// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";

/// The parameters an organizer chooses when creating an event.
struct EventParams {
    string name;
    string symbol;
    uint128 ticketPrice; // wei
    uint32 maxSupply;
    uint40 date; // unix timestamp
    uint16 maxMarkupBps; // maximum resale markup, in basis points
    string baseTokenURI; // e.g. "ipfs://<CID>/"
}

/// The functions of an event's ticket contract used by TicketMarketplace.
interface IEventTicket is IERC721 {
    function organizer() external view returns (address);

    function isCancelled() external view returns (bool);

    function hasStarted() external view returns (bool);

    function maxResalePrice() external view returns (uint256);
}
