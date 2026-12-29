// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

/// @title What both ends of the TipBoxCoin bridge have in common
/// @notice TIPX locked on the TipBoxCoin network exists as a token on BNB Smart Chain, one for one. Each end records an
///         order for every transfer that starts there. The signers watch both networks and sign a transfer once it is
///         final. Anyone can then complete it at the other end with these signatures.
///  - A transfer needs the signatures of `threshold` signers and can be completed only once.
///  - No more than `dailyLimit` can arrive per day (UTC), whatever the signers sign. The same limit holds for what can start
///    here per day, so that transfers do not pile up at the other end. Both ends should have the same limits.
///  - The owner and every signer can stop the bridge at once. A signer's stop ends by itself after three days, unless that
///    signer renews it.
///  - Lower limits apply at once. Higher limits, new signers and a new owner have to be announced two days before.
///  - No function takes locked TIPX out, or creates tokens, in any other way.
///  - So whoever uses the bridge relies on its owner and signers. Enough signers together could sign a transfer that never
///    started; the daily limit bounds what could be lost that way in a day. The owner chooses the signers and the limits, and
///    could stop the bridge while a change is on its way, so the owner's key alone could take everything after two days.
abstract contract BridgeEnd {
    uint256 public constant DELAY = 2 days; // between the announcement of a change and the change
    uint256 public constant WINDOW = 7 days; // how long it can then be made before it has to be announced again
    uint256 public constant SIGNER_STOP = 3 days; // how long a stop by a signer lasts
    uint256 public constant LEAST = 1 ether; // no transfer is smaller, so nobody can use up order numbers for nothing
    uint256 public constant MAX_SIGNERS = 10;
    bytes32 private constant COMPLETE = keccak256("TipBoxCoin bridge: complete transfer");

    struct Order {
        address from;
        uint64 blockNumber;
        address to; // the receiver at the other end
        uint64 time;
        uint256 amount;
    }

    struct Settings {
        address[] signers; // in ascending order
        uint256 threshold;
        uint256 minTransfer; // for transfers that start here
        uint256 maxTransfer; // for transfers that start here
        uint256 dailyLimit; // for all that start here in a day, and for all that arrive here in a day
    }

    struct Daily {
        uint256 day;
        uint256 amount;
    }

    address public immutable otherEnd; // the contract at the other end
    address public owner;
    address public nextOwner;
    uint64 public ownerFrom; // when the next owner may take over
    uint64 public pendingFrom; // when the pending settings may take effect; 0: nothing is pending
    uint256 public pausedUntil;
    Daily private _started;
    Daily private _arrived;
    Settings private _settings;
    Settings private _pending;
    Order[] private _orders;
    mapping(address => uint256[]) private _sentBy;
    mapping(uint256 number => bool) public completed; // transfers of the other end that have arrived here

    event Started(uint256 indexed number, address indexed from, address indexed to, uint256 amount);
    event Completed(uint256 indexed number, address indexed to, uint256 amount);
    event Paused(address indexed by, uint256 until);
    event Unpaused();
    event SettingsProposed(Settings settings, uint256 from);
    event SettingsCancelled();
    event SettingsChanged(Settings settings);
    event OwnerOffered(address indexed next, uint256 from);
    event OwnerChanged(address indexed owner);

    error NotAllowed();
    error IsPaused();
    error BadAddress();
    error BadAmount();
    error BadSettings();
    error BadSignatures();
    error AlreadyCompleted();
    error DailyLimitReached();
    error TooEarly();
    error TooLate();
    error TransferFailed();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotAllowed();
        _;
    }

    constructor(address owner_, address otherEnd_, Settings memory s) {
        if (owner_ == address(0) || otherEnd_ == address(0) || otherEnd_ == address(this)) revert BadAddress();
        otherEnd = otherEnd_;
        owner = owner_;
        emit OwnerChanged(owner_);
        _check(s);
        _settings = s;
        emit SettingsChanged(s);
    }

    // ------------------------------ transfers ------------------------------

    /// Records a transfer that starts here. The caller has already taken the money.
    function _start(address to, uint256 amount) internal {
        if (paused()) revert IsPaused();
        // neither end can receive a transfer, and nobody holds the address of this end on the other network
        if (to == address(0) || to == address(this) || to == otherEnd) revert BadAddress();
        if (amount < _settings.minTransfer || amount > _settings.maxTransfer) revert BadAmount();
        _count(_started, amount);
        uint256 number = _orders.length;
        _orders.push(Order(msg.sender, uint64(block.number), to, uint64(block.timestamp), amount));
        _sentBy[msg.sender].push(number);
        emit Started(number, msg.sender, to, amount);
    }

    /// Checks a transfer that started at the other end and marks it as completed. The caller then pays it out.
    function _complete(uint256 number, address to, uint256 amount, bytes[] calldata signatures) internal {
        if (paused()) revert IsPaused();
        if (completed[number]) revert AlreadyCompleted();
        if (amount < LEAST) revert BadAmount();
        bytes32 message = MessageHashUtils.toEthSignedMessageHash(digest(number, to, amount));
        address last;
        uint256 valid;
        for (uint256 i; i < signatures.length; i++) {
            address signer = ECDSA.recover(message, signatures[i]);
            if (signer <= last) revert BadSignatures(); // ascending order, so nobody counts twice
            last = signer;
            if (isSigner(signer)) valid++;
        }
        if (valid < _settings.threshold) revert BadSignatures();
        completed[number] = true;
        _count(_arrived, amount);
        emit Completed(number, to, amount);
    }

    /// Counts `amount` towards the limit of today.
    function _count(Daily storage d, uint256 amount) private {
        uint256 today = block.timestamp / 1 days;
        if (d.day != today) (d.day, d.amount) = (today, 0);
        d.amount += amount;
        if (d.amount > _settings.dailyLimit) revert DailyLimitReached();
    }

    /// What the signers sign, as a personal message. It is valid only for this contract on this network.
    function digest(uint256 number, address to, uint256 amount) public view returns (bytes32) {
        return keccak256(abi.encode(COMPLETE, block.chainid, address(this), number, to, amount));
    }

    // -------------------------------- control --------------------------------

    /// The owner stops the bridge until `unpause`, a signer for three days.
    function pause() external {
        uint256 until = type(uint256).max;
        if (msg.sender != owner) {
            if (!isSigner(msg.sender)) revert NotAllowed();
            until = block.timestamp + SIGNER_STOP;
        }
        if (until > pausedUntil) pausedUntil = until; // a signer cannot shorten a stop by the owner
        emit Paused(msg.sender, pausedUntil);
    }

    function unpause() external onlyOwner {
        pausedUntil = 0;
        emit Unpaused();
    }

    /// Only downwards, and at once. A transfer that has already started and is larger than the new daily limit of the other
    /// end waits until that limit is raised again.
    function lowerLimits(uint256 maxTransfer, uint256 dailyLimit) external onlyOwner {
        if (maxTransfer > _settings.maxTransfer || dailyLimit > _settings.dailyLimit) revert BadSettings();
        if (maxTransfer > dailyLimit) revert BadSettings();
        (_settings.maxTransfer, _settings.dailyLimit) = (maxTransfer, dailyLimit);
        emit SettingsChanged(_settings);
    }

    function proposeSettings(Settings calldata s) external onlyOwner {
        _check(s);
        _pending = s;
        pendingFrom = uint64(block.timestamp + DELAY);
        emit SettingsProposed(s, pendingFrom);
    }

    function cancelSettings() external onlyOwner {
        delete _pending;
        pendingFrom = 0;
        emit SettingsCancelled();
    }

    function applySettings() external onlyOwner {
        _ripe(pendingFrom);
        _settings = _pending;
        delete _pending;
        pendingFrom = 0;
        emit SettingsChanged(_settings);
    }

    function _check(Settings memory s) private pure {
        uint256 n = s.signers.length;
        // more than half of the signers, so two groups can never act against each other
        if (n == 0 || n > MAX_SIGNERS || s.threshold > n || s.threshold * 2 <= n) revert BadSettings();
        if (s.minTransfer < LEAST || s.minTransfer > s.maxTransfer || s.maxTransfer > s.dailyLimit) revert BadSettings();
        address last;
        for (uint256 i; i < n; i++) {
            if (s.signers[i] <= last) revert BadSettings();
            last = s.signers[i];
        }
    }

    /// A change that was announced can be made after two days, and then for a week.
    function _ripe(uint256 from) private view {
        if (from == 0 || block.timestamp < from) revert TooEarly();
        if (block.timestamp > from + WINDOW) revert TooLate();
    }

    /// The new owner has to accept, so a mistyped address can never take over. The two days give an owner whose key was
    /// stolen time to take the offer back: a new offer replaces the old one, and address(0) is no offer.
    function offerOwner(address next) external onlyOwner {
        nextOwner = next;
        ownerFrom = uint64(block.timestamp + DELAY);
        emit OwnerOffered(next, ownerFrom);
    }

    function acceptOwner() external {
        if (msg.sender != nextOwner || msg.sender == address(0)) revert NotAllowed();
        _ripe(ownerFrom);
        (owner, nextOwner) = (msg.sender, address(0));
        emit OwnerChanged(msg.sender);
    }

    // --------------------------------- views ---------------------------------

    function isSigner(address a) public view returns (bool) {
        uint256 n = _settings.signers.length;
        for (uint256 i; i < n; i++) if (_settings.signers[i] == a) return true;
        return false;
    }

    function settings() external view returns (Settings memory current, Settings memory pending) {
        return (_settings, _pending);
    }

    function paused() public view returns (bool) {
        return block.timestamp < pausedUntil;
    }

    /// How much can still start here today, and how much can still arrive.
    function leftToday() external view returns (uint256 start, uint256 arrive) {
        return (_left(_started), _left(_arrived));
    }

    function _left(Daily storage d) private view returns (uint256) {
        uint256 used = block.timestamp / 1 days == d.day ? d.amount : 0;
        return used >= _settings.dailyLimit ? 0 : _settings.dailyLimit - used;
    }

    /// From when an announced change can be made: new settings, and a new owner. 0: none is announced.
    function announced() external view returns (uint256 newSettings, uint256 newOwner) {
        if (block.timestamp <= pendingFrom + WINDOW) newSettings = pendingFrom;
        if (nextOwner != address(0) && block.timestamp <= ownerFrom + WINDOW) newOwner = ownerFrom;
    }

    /// Number of orders recorded here.
    function count() external view returns (uint256) {
        return _orders.length;
    }

    /// Up to `n` orders from number `start` on.
    function orders(uint256 start, uint256 n) external view returns (Order[] memory list) {
        uint256 total = _orders.length;
        uint256 c = start >= total ? 0 : total - start;
        if (c > n) c = n;
        list = new Order[](c);
        for (uint256 i; i < c; i++) list[i] = _orders[start + i];
    }

    /// The newest `n` orders of `from`, newest first.
    function sentBy(address from, uint256 n) external view returns (uint256[] memory numbers, Order[] memory list) {
        uint256[] storage all = _sentBy[from];
        uint256 c = all.length < n ? all.length : n;
        numbers = new uint256[](c);
        list = new Order[](c);
        for (uint256 i; i < c; i++) {
            numbers[i] = all[all.length - 1 - i];
            list[i] = _orders[numbers[i]];
        }
    }

    function completedList(uint256[] calldata numbers) external view returns (bool[] memory done) {
        done = new bool[](numbers.length);
        for (uint256 i; i < numbers.length; i++) done[i] = completed[numbers[i]];
    }
}

/// @title The end on the TipBoxCoin network
/// @notice Holds the TIPX that exists as a token on BNB Smart Chain.
contract TipxVault is BridgeEnd {
    event ToppedUp(address indexed from, uint256 amount);

    constructor(address owner_, address otherEnd_, Settings memory s) BridgeEnd(owner_, otherEnd_, s) {}

    /// Locks TIPX here for `to` on BNB Smart Chain.
    function send(address to) external payable {
        _start(to, msg.value);
    }

    /// TIPX sent from an ordinary wallet goes to the same address on BNB Smart Chain. A contract does not have that
    /// address there, so it has to name the receiver with `send`.
    receive() external payable {
        if (msg.sender.code.length != 0) revert NotAllowed();
        _start(msg.sender, msg.value);
    }

    /// Adds TIPX to the vault without starting a transfer, for example to make good a loss. It cannot be taken back.
    function topUp() external payable {
        emit ToppedUp(msg.sender, msg.value);
    }

    /// Unlocks TIPX that was sent back from BNB Smart Chain.
    function complete(uint256 number, address to, uint256 amount, bytes[] calldata signatures) external {
        _complete(number, to, amount, signatures);
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}

/// @title TIPX on BNB Smart Chain
/// @notice One token here stands for one TIPX that is locked on the TipBoxCoin network.
contract BridgedTipx is ERC20, BridgeEnd {
    uint256 public constant MAX_SUPPLY = 100_000_000 ether; // there will never be more TIPX than this

    constructor(address owner_, address otherEnd_, Settings memory s)
        ERC20("TipBoxCoin", "TIPX")
        BridgeEnd(owner_, otherEnd_, s)
    {}

    /// Sends tokens back: they disappear here, and the same amount of TIPX is unlocked for `to` on the TipBoxCoin network.
    function send(address to, uint256 amount) external {
        _burn(msg.sender, amount);
        _start(to, amount);
    }

    /// Creates the tokens for TIPX that was locked on the TipBoxCoin network.
    function complete(uint256 number, address to, uint256 amount, bytes[] calldata signatures) external {
        _complete(number, to, amount, signatures);
        _mint(to, amount);
        if (totalSupply() > MAX_SUPPLY) revert BadAmount();
    }

    /// Tokens sent to this contract by mistake would be lost, so that is refused.
    function _update(address from, address to, uint256 value) internal override {
        if (to == address(this)) revert BadAddress();
        super._update(from, to, value);
    }
}
