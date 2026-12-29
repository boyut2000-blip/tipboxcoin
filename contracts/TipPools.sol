// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @title The address of one tip pool
/// @notice Whatever a guest sends here, from any wallet or exchange, is a tip for that pool. The money stays at this
///         address until payday. It obeys only the TipPools contract, which can only pay the people in the pool.
contract PoolVault {
    address public immutable tipPools = msg.sender;

    function send(IERC20 token, address to, uint256 amount) external returns (bool) {
        require(msg.sender == tipPools);
        (bool ok, bytes memory r) = address(token).call(abi.encodeCall(IERC20.transfer, (to, amount)));
        return ok && (r.length == 0 ? address(token).code.length > 0 : r.length >= 32 && abi.decode(r, (uint256)) == 1);
    }
}

/// @title TipBoxCoin tip pools for ERC-20 tokens such as USDT on BNB Smart Chain
/// @notice One rule: a tip is shared equally by everyone who is active in the pool.
///  - Each pool takes one token, chosen when it opens, and keeps its money at its own address, apart from all others.
///  - A tip is a plain transfer to the pool's address. Guests never give this contract any access to their wallet.
///  - There are no roles and no percentages, and nobody can set one.
///  - Someone who joins does not share in earlier tips. Someone who leaves keeps what they earned.
///  - Shares become payable every 15 days. Anyone can start a payout that is due, so a manager cannot delay it.
///  - A manager, or an assistant whom the manager appoints, adds and removes staff and so decides who shares in the tips to
///    come. Everyone can see the list and every change. No function lets them, or us, take money out of a pool or change how
///    a past tip was shared.
///  - A different token sent here by mistake is not lost: it can be shared too, see shareOther.
contract TipPools {
    uint256 public constant PERIOD = 15 days;
    uint256 public constant MAX_ASSISTANTS = 10;

    struct Pool {
        address manager;
        bool verified; // the verifier has checked that the business is real; gives no access to money
        bool closed; // tells guests not to send tips; what arrives anyway is still shared
        bool paying; // a payout is running
        bool retry; // a payment failed in the last payout, so the next one is due even without new tips
        bool checked; // is or was verified
        uint32 active; // number of people who share
        address vault; // the pool's address
        uint64 periodStart;
        IERC20 token; // what the tips are paid in
        address nextManager;
        uint32 roundPeople;
        string name;
        string place;
        uint256 perPerson; // what one person who was there from the start has earned
        uint256 target; // the value of perPerson up to which the last payout pays
        uint256 remainder; // the few smallest units that could not be divided; added to the next tip
        uint256 total; // credited since the pool opened
        uint256 paid; // paid since the pool opened
        uint256 roundPaid;
        uint256 cursor; // people left in the running payout
    }

    struct Member {
        uint256 seen; // perPerson up to which this person's share has been settled
        uint256 saved; // earned and not yet paid: by someone who left, or because a transfer failed
        uint64 since; // on the list without a break since then
        uint64 left; // when this person last left the team
        bool active;
        bool listed;
        bool known;
    }

    struct PoolInfo {
        uint256 id;
        Pool data;
        uint256 waiting; // arrived and not divided yet
        bool payoutDue;
    }

    struct Entry {
        uint64 time;
        uint32 people;
        bool payout; // false: the tips of one day, true: a finished payout
        uint152 amount;
    }

    address public verifier;
    address public nextVerifier;
    uint256 public count;
    mapping(bytes32 => uint256) public opened; // how many pools one person has opened under the same name and place
    mapping(uint256 id => Pool) private _pool;
    mapping(uint256 id => address[]) private _list;
    mapping(uint256 id => mapping(address => Member)) private _member;
    mapping(uint256 id => mapping(address => bool)) public isAssistant; // may edit the staff list, for example HR
    mapping(uint256 id => address[]) private _assistants;
    mapping(uint256 id => Entry[]) private _history;
    mapping(address => uint256[]) private _worksAt;
    mapping(address => uint256[]) private _runs; // pools that this address manages, managed or assisted
    mapping(address => mapping(uint256 id => bool)) private _linked;
    uint256[] private _checked; // pools that are or were verified
    bool private transient _busy;

    event PoolOpened(uint256 indexed id, address indexed manager, address indexed token, address vault, string name, string place);
    event StaffChanged(uint256 indexed id, address indexed person, bool active);
    event Credited(uint256 indexed id, uint256 amount, uint256 people);
    event Paid(uint256 indexed id, address indexed person, uint256 amount);
    event PayoutFinished(uint256 indexed id, uint256 amount, uint256 people);
    event OtherTokenShared(uint256 indexed id, address indexed otherToken, uint256 share, uint256 people);
    event StatusChanged(uint256 indexed id, bool verified, bool closed);
    event AssistantChanged(uint256 indexed id, address indexed who, bool allowed);
    event ManagerOffered(uint256 indexed id, address indexed next);
    event ManagerChanged(uint256 indexed id, address indexed manager);
    event VerifierOffered(address indexed next);
    event VerifierChanged(address indexed verifier);

    error NotAllowed();
    error BadText();
    error BadAddress();
    error AlreadyInTeam();
    error NotInTeam();
    error NoSuchPool();
    error EmptyTeam();
    error TooSmall();
    error TooMany();
    error NotDue();
    error LowGas();
    error TransferFailed();
    error Busy();

    modifier onlyManager(uint256 id) {
        if (msg.sender != _pool[id].manager) revert NotAllowed();
        _;
    }

    modifier staffEditor(uint256 id) {
        if (msg.sender != _pool[id].manager && !isAssistant[id][msg.sender]) revert NotAllowed();
        _;
    }

    /// Nothing that moves money or changes shares can be called from inside another such call.
    modifier once() {
        if (_busy) revert Busy();
        _busy = true;
        _;
        _busy = false;
    }

    constructor(address verifier_) {
        verifier = verifier_;
        emit VerifierChanged(verifier_);
    }

    // ------------------------------- business -------------------------------

    /// The pool's address depends only on who opens it, its name and its place. If a guest sends money over the wrong
    /// network, the same person can therefore open the same pool there, add the team and have the money shared. This
    /// needs a copy of this contract on that network, and an ordinary wallet that exists on both.
    function openPool(IERC20 token, string calldata name, string calldata place) external returns (uint256 id) {
        if (address(token).code.length == 0) revert BadAddress();
        token.balanceOf(address(this)); // reverts if it does not answer like a token
        if (bytes(name).length == 0 || bytes(name).length > 80 || bytes(place).length > 80) revert BadText();
        id = ++count;
        Pool storage p = _pool[id];
        p.manager = msg.sender;
        p.token = token;
        bytes32 key = keccak256(abi.encode(msg.sender, name, place));
        p.vault = address(new PoolVault{salt: keccak256(abi.encode(key, opened[key]++))}());
        p.periodStart = uint64(block.timestamp);
        p.name = name;
        p.place = place;
        _link(msg.sender, id);
        emit PoolOpened(id, msg.sender, address(token), p.vault, name, place);
    }

    function addStaff(uint256 id, address[] calldata people) external once staffEditor(id) {
        _credit(id); // tips that have already arrived belong to the team as it was
        Pool storage p = _pool[id];
        for (uint256 i; i < people.length; i++) {
            address a = people[i];
            if (a == address(0) || a == address(this) || a == address(p.token) || a == p.vault) revert BadAddress();
            Member storage m = _member[id][a];
            if (m.active) revert AlreadyInTeam();
            m.active = true;
            m.seen = p.perPerson;
            if (!m.listed) {
                m.listed = true;
                m.since = uint64(block.timestamp);
                _list[id].push(a);
            }
            if (!m.known) {
                m.known = true;
                _worksAt[a].push(id);
            }
            emit StaffChanged(id, a, true);
        }
        p.active += uint32(people.length);
    }

    function removeStaff(uint256 id, address[] calldata people) external once staffEditor(id) {
        _credit(id);
        for (uint256 i; i < people.length; i++) _remove(id, people[i]);
    }

    /// People can also leave by themselves.
    function leave(uint256 id) external once {
        _credit(id);
        _remove(id, msg.sender);
    }

    function _remove(uint256 id, address a) private {
        Pool storage p = _pool[id];
        Member storage m = _member[id][a];
        if (!m.active) revert NotInTeam();
        m.saved += p.perPerson - m.seen; // paid in the next payout
        m.seen = p.perPerson;
        m.active = false;
        m.left = uint64(block.timestamp);
        p.active--;
        emit StaffChanged(id, a, false);
    }

    function setClosed(uint256 id, bool closed) external onlyManager(id) {
        _pool[id].closed = closed;
        emit StatusChanged(id, _pool[id].verified, closed);
    }

    function setAssistant(uint256 id, address who, bool allowed) external onlyManager(id) {
        if (isAssistant[id][who] == allowed) return;
        address[] storage list = _assistants[id];
        if (allowed) {
            if (who == address(0)) revert BadAddress();
            if (list.length >= MAX_ASSISTANTS) revert TooMany();
            list.push(who);
            _link(who, id);
        } else {
            uint256 i;
            while (list[i] != who) i++;
            list[i] = list[list.length - 1];
            list.pop();
        }
        isAssistant[id][who] = allowed;
        emit AssistantChanged(id, who, allowed);
    }

    /// The new manager has to accept, so a mistyped address can never take over. The hand-over clears the assistants
    /// and the "verified" mark: both belonged to the previous manager.
    function offerPool(uint256 id, address next) external onlyManager(id) {
        _pool[id].nextManager = next;
        emit ManagerOffered(id, next);
    }

    function acceptPool(uint256 id) external {
        Pool storage p = _pool[id];
        if (msg.sender != p.nextManager || msg.sender == address(0)) revert NotAllowed();
        p.manager = msg.sender;
        p.nextManager = address(0);
        p.verified = false;
        address[] storage list = _assistants[id];
        while (list.length > 0) {
            address a = list[list.length - 1];
            isAssistant[id][a] = false;
            list.pop();
            emit AssistantChanged(id, a, false);
        }
        _link(msg.sender, id);
        emit ManagerChanged(id, msg.sender);
        emit StatusChanged(id, false, p.closed);
    }

    function _link(address who, uint256 id) private {
        if (_linked[who][id]) return;
        _linked[who][id] = true;
        _runs[who].push(id);
    }

    /// The verifier can mark a business as checked, and nothing else. `manager` is who was checked, so the mark cannot land
    /// on somebody who took the pool over in the meantime.
    function setVerified(uint256 id, address manager, bool verified) external {
        if (msg.sender != verifier) revert NotAllowed();
        Pool storage p = _pool[id];
        if (p.manager == address(0)) revert NoSuchPool();
        if (p.manager != manager) revert BadAddress();
        p.verified = verified;
        if (verified && !p.checked) {
            p.checked = true;
            _checked.push(id);
        }
        emit StatusChanged(id, verified, p.closed);
    }

    /// The new verifier has to accept, like a new manager.
    function offerVerifier(address next) external {
        if (msg.sender != verifier) revert NotAllowed();
        nextVerifier = next;
        emit VerifierOffered(next);
    }

    function acceptVerifier() external {
        if (msg.sender != nextVerifier || msg.sender == address(0)) revert NotAllowed();
        (verifier, nextVerifier) = (msg.sender, address(0));
        emit VerifierChanged(msg.sender);
    }

    // --------------------------------- tips ---------------------------------

    /// Divides what has arrived since the last time. Anyone may call it, but nobody has to: every change of the staff
    /// list and every payout does it first. So a tip always goes to the people who were active when it arrived.
    /// Tips that arrive while nobody is in the pool wait for the first person.
    function credit(uint256 id) external once {
        _credit(id);
    }

    function _credit(uint256 id) private {
        Pool storage p = _pool[id];
        if (p.active == 0) return;
        uint256 fresh = _fresh(p);
        if (fresh == 0) return;
        uint256 all = fresh + p.remainder;
        uint256 share = all / p.active;
        p.perPerson += share;
        p.remainder = all - share * p.active;
        p.total += fresh;
        _record(id, false, p.active, fresh);
        emit Credited(id, fresh, p.active);
    }

    /// What lies at the pool's address and has not been divided yet.
    function _fresh(Pool storage p) private view returns (uint256) {
        uint256 divided = p.total - p.paid;
        uint256 balance = p.token.balanceOf(p.vault);
        return balance > divided ? balance - divided : 0;
    }

    /// The tips of one day share one entry, so nobody can bury the history under many tiny tips.
    function _record(uint256 id, bool payout, uint32 people, uint256 amount) private {
        Entry[] storage h = _history[id];
        if (!payout && h.length > 0) {
            Entry storage last = h[h.length - 1];
            if (!last.payout && last.people == people && last.time / 1 days == block.timestamp / 1 days) {
                last.amount = _short(last.amount + amount);
                return;
            }
        }
        h.push(Entry(uint64(block.timestamp), people, payout, _short(amount)));
    }

    function _short(uint256 amount) private pure returns (uint152) {
        return amount > type(uint152).max ? type(uint152).max : uint152(amount);
    }

    /// A guest may send a different token to the pool's address by mistake. Anyone can have it shared at once, equally
    /// among everyone who has been on the list for at least 15 days. So nobody can put their own wallets on the list
    /// just for this. A new pool should get its whole team in one call, because whoever is added first counts first.
    /// If one of them cannot receive this token, that share stays here, and the next call shares it among everyone again.
    /// Works for teams of up to a few hundred people. The pool's own token can never leave this way.
    function shareOther(uint256 id, IERC20 other) external once {
        Pool storage p = _pool[id];
        if (other == p.token) revert BadAddress();
        address[] storage list = _list[id];
        uint256 n = list.length;
        uint256 people;
        for (uint256 i; i < n; i++) if (_settled(id, list[i])) people++;
        if (people == 0) revert EmptyTeam();
        uint256 before = p.token.balanceOf(p.vault);
        uint256 share = other.balanceOf(p.vault) / people;
        if (share == 0) revert TooSmall();
        people = 0;
        for (uint256 i; i < n; i++) {
            address a = list[i];
            if (!_settled(id, a)) continue;
            if (PoolVault(p.vault).send(other, a, share)) people++;
            else if (gasleft() < 100_000) revert LowGas(); // nobody can make a payment fail by sending too little gas
        }
        if (people == 0) revert TransferFailed();
        if (p.token.balanceOf(p.vault) < before) revert TransferFailed(); // `other` was the same money under a second address
        emit OtherTokenShared(id, address(other), share, people);
    }

    function _settled(uint256 id, address a) private view returns (bool) {
        return block.timestamp >= _member[id][a].since + PERIOD;
    }

    // -------------------------------- payout --------------------------------

    function _due(Pool storage p) private view returns (bool) {
        return p.paying
            || (block.timestamp >= p.periodStart + PERIOD && (p.retry || p.perPerson + _waitingShare(p) > p.target));
    }

    /// Starts or continues a payout that is due, and pays at most `n` people in one call.
    function distribute(uint256 id, uint256 n) external once {
        Pool storage p = _pool[id];
        if (n == 0 || !_due(p)) revert NotDue();
        address[] storage list = _list[id];
        if (!p.paying) {
            _credit(id);
            p.paying = true;
            p.retry = false;
            p.target = p.perPerson;
            p.periodStart += uint64((block.timestamp - p.periodStart) / PERIOD * PERIOD);
            p.cursor = list.length;
            p.roundPaid = 0;
            p.roundPeople = 0;
        }
        uint256 i = p.cursor;
        uint256 end = i > n ? i - n : 0;
        p.cursor = end;
        if (end == 0) p.paying = false;
        uint256 sent;
        uint32 people;
        while (i > end) {
            i--;
            address a = list[i];
            Member storage m = _member[id][a];
            uint256 amount = m.saved;
            m.saved = 0;
            if (m.active && p.target > m.seen) {
                amount += p.target - m.seen;
                m.seen = p.target;
            }
            if (amount > 0) {
                if (PoolVault(p.vault).send(p.token, a, amount)) {
                    sent += amount;
                    people++;
                    emit Paid(id, a, amount);
                } else {
                    if (gasleft() < 100_000) revert LowGas(); // nobody can make a payment fail by sending too little gas
                    m.saved = amount; // tried again in the next payout
                    p.retry = true;
                    continue;
                }
            }
            // Someone who left has now received the last payment, but drops off the list only 15 days after leaving.
            // Otherwise a manager could remove colleagues and add them back on payday, to restart their time for shareOther.
            if (!m.active && block.timestamp >= m.left + PERIOD) {
                m.listed = false;
                list[i] = list[list.length - 1];
                list.pop();
            }
        }
        p.paid += sent;
        p.roundPaid += sent;
        p.roundPeople += people;
        if (end == 0) {
            _record(id, true, p.roundPeople, p.roundPaid);
            emit PayoutFinished(id, p.roundPaid, p.roundPeople);
        }
    }

    // --------------------------------- views ---------------------------------

    /// Share per person of the tips that have arrived but have not been divided yet.
    function _waitingShare(Pool storage p) private view returns (uint256) {
        if (p.active == 0) return 0;
        uint256 fresh = _fresh(p);
        return fresh == 0 ? 0 : (fresh + p.remainder) / p.active;
    }

    function pool(uint256 id) public view returns (PoolInfo memory) {
        Pool storage p = _pool[id];
        if (p.manager == address(0)) revert NoSuchPool();
        return PoolInfo(id, p, _fresh(p), _due(p));
    }

    /// Several pools of one token. An entry with id 0 means: no such pool, or it takes another token. The views below
    /// also leave out pools of other tokens, so a pool with a broken token cannot make them unreadable.
    function pools(IERC20 token, uint256[] calldata ids) external view returns (PoolInfo[] memory r) {
        r = new PoolInfo[](ids.length);
        for (uint256 i; i < ids.length; i++) {
            Pool storage p = _pool[ids[i]];
            if (p.manager != address(0) && p.token == token) r[i] = pool(ids[i]);
        }
    }

    function earned(uint256 id, address a) public view returns (uint256) {
        Pool storage p = _pool[id];
        Member storage m = _member[id][a];
        return m.saved + (m.active ? p.perPerson - m.seen + _waitingShare(p) : 0);
    }

    function isActive(uint256 id, address a) external view returns (bool) {
        return _member[id][a].active;
    }

    function staff(uint256 id, uint256 start, uint256 n)
        external
        view
        returns (address[] memory people, uint256[] memory amounts, bool[] memory active)
    {
        address[] storage list = _list[id];
        uint256 c = start >= list.length ? 0 : list.length - start;
        if (c > n) c = n;
        people = new address[](c);
        amounts = new uint256[](c);
        active = new bool[](c);
        for (uint256 i; i < c; i++) {
            address a = list[start + i];
            (people[i], amounts[i], active[i]) = (a, earned(id, a), _member[id][a].active);
        }
    }

    function assistants(uint256 id) external view returns (address[] memory) {
        return _assistants[id];
    }

    /// The pools of one token where `a` works or worked, newest first, with what has not been paid yet. Looks at `n`
    /// of the `total` records, starting with record `start`.
    function placesOf(address a, IERC20 token, uint256 start, uint256 n)
        external
        view
        returns (uint256 total, uint256[] memory ids, uint256[] memory amounts, bool[] memory active, bool[] memory verified)
    {
        (total, ids) = _page(_worksAt[a], token, start, n);
        amounts = new uint256[](ids.length);
        active = new bool[](ids.length);
        verified = new bool[](ids.length);
        for (uint256 i; i < ids.length; i++) {
            (amounts[i], active[i], verified[i]) = (earned(ids[i], a), _member[ids[i]][a].active, _pool[ids[i]].verified);
        }
    }

    /// The pools of one token that `a` manages or assists, or once did, newest first. Read in the same way.
    function runsOf(address a, IERC20 token, uint256 start, uint256 n)
        external
        view
        returns (uint256 total, uint256[] memory ids, bool[] memory allowed, bool[] memory verified)
    {
        (total, ids) = _page(_runs[a], token, start, n);
        allowed = new bool[](ids.length);
        verified = new bool[](ids.length);
        for (uint256 i; i < ids.length; i++) {
            uint256 id = ids[i];
            (allowed[i], verified[i]) = (_pool[id].manager == a || isAssistant[id][a], _pool[id].verified);
        }
    }

    /// The pools of one token whose business has been checked, newest first. Read in the same way.
    function verifiedPools(IERC20 token, uint256 start, uint256 n) external view returns (uint256 total, uint256[] memory ids) {
        (total, ids) = _page(_checked, token, start, n);
        uint256 k;
        for (uint256 i; i < ids.length; i++) if (_pool[ids[i]].verified) ids[k++] = ids[i];
        _cut(ids, k);
    }

    function _page(uint256[] storage list, IERC20 token, uint256 start, uint256 n)
        private
        view
        returns (uint256 total, uint256[] memory ids)
    {
        total = list.length;
        uint256 c = start >= total ? 0 : total - start;
        if (c > n) c = n;
        ids = new uint256[](c);
        uint256 k;
        for (uint256 i; i < c; i++) {
            uint256 id = list[total - 1 - start - i];
            if (_pool[id].token == token) ids[k++] = id;
        }
        _cut(ids, k);
    }

    /// Shortens an array in memory.
    function _cut(uint256[] memory list, uint256 length) private pure {
        assembly ("memory-safe") {
            mstore(list, length)
        }
    }

    /// Newest first; `n` entries starting with entry `start`.
    function history(uint256 id, uint256 start, uint256 n) external view returns (uint256 total, Entry[] memory entries) {
        Entry[] storage h = _history[id];
        total = h.length;
        uint256 c = start >= total ? 0 : total - start;
        if (c > n) c = n;
        entries = new Entry[](c);
        for (uint256 i; i < c; i++) entries[i] = h[total - 1 - start - i];
    }
}
