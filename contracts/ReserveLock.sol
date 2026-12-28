// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @title TipBoxCoin reserve lock
/// @notice Holds the project reserve and releases it in ten equal parts, one part per year.
///         The first part opens one year after the contract is created.
///         There is no owner, no early exit, no pause and no upgrade.
contract ReserveLock {
    /// Number of equal parts and the time between them.
    uint256 public constant PARTS = 10;
    uint256 public constant INTERVAL = 365 days;

    /// Set once when the contract is created and never changed.
    uint256 public immutable start;
    uint256 public immutable total;

    /// The only address that can withdraw what has been released.
    address public beneficiary;
    address public pendingBeneficiary;
    uint256 public withdrawn;

    event Locked(address indexed beneficiary, uint256 amount, uint256 firstRelease, uint256 lastRelease);
    event Withdrawn(address indexed beneficiary, uint256 amount);
    event BeneficiaryProposed(address indexed current, address indexed proposed);
    event BeneficiaryChanged(address indexed previous, address indexed current);

    error NothingToLock();
    error NotBeneficiary();
    error NotProposed();
    error NotReleased();
    error TransferFailed();

    /// Everything sent with the creation of the contract is locked for its creator.
    constructor() payable {
        if (msg.value == 0) revert NothingToLock();
        start = block.timestamp;
        total = msg.value;
        beneficiary = msg.sender;
        emit Locked(msg.sender, msg.value, block.timestamp + INTERVAL, block.timestamp + PARTS * INTERVAL);
    }

    /// Released so far, including what has already been withdrawn.
    function released() public view returns (uint256) {
        uint256 n = (block.timestamp - start) / INTERVAL;
        return n >= PARTS ? total : total * n / PARTS;
    }

    /// Released and not yet withdrawn.
    function available() public view returns (uint256) {
        return released() - withdrawn;
    }

    /// Time of the next release, or 0 when everything has been released.
    function nextRelease() external view returns (uint256) {
        uint256 n = (block.timestamp - start) / INTERVAL;
        return n >= PARTS ? 0 : start + (n + 1) * INTERVAL;
    }

    /// Withdraws released coins to the beneficiary. Coins that are still locked cannot be withdrawn.
    function withdraw(uint256 amount) external {
        if (msg.sender != beneficiary) revert NotBeneficiary();
        if (amount == 0 || amount > available()) revert NotReleased();
        withdrawn += amount;
        emit Withdrawn(msg.sender, amount);
        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// The beneficiary can move to a new wallet. The new wallet has to accept,
    /// so a wrong address can never take over. Propose address(0) to cancel.
    function proposeBeneficiary(address next) external {
        if (msg.sender != beneficiary) revert NotBeneficiary();
        pendingBeneficiary = next;
        emit BeneficiaryProposed(msg.sender, next);
    }

    function acceptBeneficiary() external {
        if (msg.sender != pendingBeneficiary || msg.sender == address(0)) revert NotProposed();
        emit BeneficiaryChanged(beneficiary, msg.sender);
        beneficiary = msg.sender;
        pendingBeneficiary = address(0);
    }
}
