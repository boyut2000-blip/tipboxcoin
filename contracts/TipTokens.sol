// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

/// @title TipBoxCoin business tokens
/// @notice A business gives tokens to its guests. Guests give them to the staff or spend them at an activity of the business,
///         and the business pays the staff for them. A token means something only at the business that gave it.
///  - A token never moves to an ordinary wallet. It is in the vault of its business, on the card of a guest, which is a key on
///    the guest's phone, or with a member of staff.
///  - Every check-in brings its gift once. The key that hands out these gifts and the desks where guests buy more tokens are
///    separate: a desk cannot give anything away. Gifts expire; tokens that a guest has bought do not, so they are still there
///    at the next visit. Guests never get money for tokens. Only the staff and partners of the business are paid for them.
///  - For every token that exists, TIPX is locked here. On pay day the business says whom it has paid, and each of them confirms
///    or denies it. Whoever has not been paid within 30 days can take the locked TIPX instead.
///  - A gift for the whole team is shared equally by everyone who is on the team at that moment. There are no roles and no
///    percentages, and nobody can set one.
///  - Guests and staff need no TIPX. They sign on their phone and anyone may hand in the signed order. Every order costs the
///    business a fixed fee in TIPX, which goes to the miners. Pay day counts as one order for every two people. The fee comes
///    out of the expense share that was put aside when the tokens were issued. If that is used up, free tokens in the vault are destroyed and their TIPX pays. Tokens that guests or
///    staff hold are never touched for this.
///  - Names, badge numbers and rooms are not stored here.
///  - The network opens a business, can stop it from creating new debts, can lower its order fee but never raise it, and can
///    give it a new key if it has lost its own; the present key has 30 days to refuse. The network cannot take tokens,
///    earnings or locked TIPX.
contract TipTokens {
    uint256 public constant ONE = 1e18; // one token
    uint256 public constant CENT = 1e16; // gifts and payments are whole hundredths of a token
    uint256 public constant WAIT = 30 days; // for the money, and for a manager to refuse a recovery
    uint256 public constant MOVE_WAIT = 7 days; // for a member of staff to refuse a move to a new phone
    uint256 public constant RESERVE = 20; // so many orders must stay affordable after a card has been given
    uint256 public constant MAX_LIST = 100; // desks and activities of one business

    uint8 public constant FOR_STAFF = 1; // what a gift is good for; 3 means both
    uint8 public constant FOR_ACTIVITIES = 2;
    uint8 public constant CAN_GIVE = 1; // what a desk may do; 3 means both
    uint8 public constant CAN_SELL = 2;

    struct Terms {
        address manager;
        address backer; // whoever locks the TIPX and gets it back
        uint256 rate; // TIPX locked for one token. It never changes.
        uint256 orderFee; // TIPX for one signed order. It can only go down.
        uint256 dailyLimit; // tokens that may go out to guests per day; this bounds what a stolen device can do
        string name;
        string worth; // what the business pays for one token, for example "1 EUR". It never changes.
    }

    struct Business {
        address manager;
        bool stopped; // no new cards, gifts or staff; everything that is owed stays payable
        uint32 active; // people who share a gift for the team
        uint32 day; // the day that `today` belongs to
        address backer;
        uint64 nextFrom; // from when on `next` may take over
        address next; // future manager
        address nextBacker;
        uint256 rate;
        uint256 orderFee;
        uint256 fees; // what is left of the expense share, in TIPX
        uint256 vault; // tokens that can be given to guests
        uint256 onCards; // tokens that guests hold
        uint256 owed; // tokens that the staff and partners hold or are waiting to be paid for
        uint256 perPerson; // what one person who was there from the start has received from gifts for the team
        uint256 dailyLimit;
        uint256 today;
        uint256 feesPaid; // TIPX that orders have cost so far
        string name;
        string worth;
    }

    struct Card {
        uint256 id;
        uint256 left; // of the gifts, good until `until`
        uint64 until;
        uint8 use; // what the gifts are good for
        uint256 bought; // paid for by the guest: these do not expire and are good for everything
    }

    struct Visit { // what a card has spent at an activity, so that no more than this can be refunded
        uint128 gift;
        uint128 bought;
    }

    struct Desk {
        address by; // a desk counts only under the manager who appointed it
        uint8 rights;
    }

    struct Person {
        bool active;
        bool listed;
        bool partner; // a company that runs an activity; it collects tokens there and hands them in like the staff
        uint64 claimedAt;
        uint64 saidPaidAt; // the business says that it has handed over the money
        uint64 movingAt; // from then on this account can move to `movingTo`
        address movingTo;
        uint256 seen; // perPerson up to which the share has been settled
        uint256 shared; // from gifts for the team
        uint256 personal; // given to this person alone, or spent with this partner
        uint256 claim; // waiting for money
    }

    struct PersonInfo {
        address who;
        Person data; // `shared` is up to date here
    }

    struct Activity {
        bool open;
        address partner; // zero: run by the business itself, so tokens spent there return to its vault
        uint256 price; // tokens for one visit; zero: any amount
        string name;
    }

    address public network;
    address public nextNetwork;
    uint256 public count;
    mapping(address => uint256) public nonces;
    mapping(address => Card) public cards;
    mapping(address card => mapping(uint256 activity => Visit)) public visits;
    mapping(uint256 id => mapping(bytes32 => bool)) public stays; // check-ins that have had their gift
    mapping(uint256 id => mapping(address => Desk)) private _desk;
    mapping(uint256 id => Business) private _business;
    mapping(uint256 id => mapping(address => Person)) private _person;
    mapping(uint256 id => address[]) private _people;
    mapping(uint256 id => address[]) private _desks;
    mapping(uint256 id => Activity[]) private _activities;
    bool private transient _busy;
    uint256 private transient _charged; // which business pays for the running order
    uint256 private transient _more; // order fees that it costs on top of one

    event BusinessOpened(uint256 indexed id, address indexed manager, address indexed backer, string name, string worth, uint256 rate, uint256 orderFee);
    event Issued(uint256 indexed id, uint256 tokens, uint256 tipx);
    event Withdrawn(uint256 indexed id, uint256 tokens, uint256 tipx);
    event ExpensesAdded(uint256 indexed id, uint256 tipx);
    event ExpensesTaken(uint256 indexed id, uint256 tipx);
    event OrderPaid(uint256 indexed id, address indexed signer, uint256 fee, uint256 destroyed);
    event CardGiven(uint256 indexed id, address indexed card, bytes32 indexed stay, uint256 amount, uint64 until, uint8 use);
    event Sold(uint256 indexed id, address indexed card, address indexed desk, uint256 amount);
    event CardMoved(uint256 indexed id, address indexed from, address indexed to, uint256 amount);
    event Refunded(uint256 indexed id, address indexed card, uint256 indexed activity, uint256 amount);
    event CardClosed(uint256 indexed id, address indexed card, uint256 returned);
    event GivenToTeam(uint256 indexed id, address indexed card, uint256 amount, uint256 people);
    event GivenToPerson(uint256 indexed id, address indexed card, address indexed who, uint256 amount);
    event Spent(uint256 indexed id, address indexed card, uint256 indexed activity, uint256 amount);
    event ActivityChanged(uint256 indexed id, uint256 indexed activity, address partner, uint256 price, bool open, string name);
    event StaffChanged(uint256 indexed id, address indexed who, bool active);
    event MoveAsked(uint256 indexed id, address indexed from, address to);
    event Moved(uint256 indexed id, address indexed from, address to);
    event Claimed(uint256 indexed id, address indexed who, uint256 amount);
    event SaidPaid(uint256 indexed id, address indexed who);
    event Denied(uint256 indexed id, address indexed who);
    event Paid(uint256 indexed id, address indexed who, uint256 amount);
    event TakenFromLock(uint256 indexed id, address indexed who, address to, uint256 amount, uint256 tipx);
    event DeskChanged(uint256 indexed id, address indexed desk, uint8 rights);
    event ManagerOffered(uint256 indexed id, address indexed next, uint64 from);
    event ManagerChanged(uint256 indexed id, address indexed manager);
    event BackerOffered(uint256 indexed id, address indexed next);
    event BackerChanged(uint256 indexed id, address indexed backer);
    event LimitChanged(uint256 indexed id, uint256 dailyLimit);
    event OrderFeeLowered(uint256 indexed id, uint256 orderFee);
    event Stopped(uint256 indexed id, bool stopped);
    event NetworkOffered(address indexed next);
    event NetworkChanged(address indexed network);

    error NotAllowed();
    error BadAddress();
    error BadAmount();
    error BadText();
    error BadDate();
    error BadSignature();
    error NoSuchBusiness();
    error NoSuchPerson();
    error NoSuchActivity();
    error AlreadyOnTeam();
    error EmptyTeam();
    error IsStopped();
    error OverDailyLimit();
    error NotEnough();
    error ExpensesLow();
    error CardExpired();
    error WrongCard();
    error NothingToPay();
    error AlreadyGiven();
    error AlreadyWaiting();
    error TooEarly();
    error TooMany();
    error TransferFailed();
    error LowGas();
    error Busy();

    /// Nothing here can run inside something else, except for an order that `relay` carries out.
    modifier once() {
        bool order = msg.sender == address(this);
        if (_busy != order) revert Busy();
        if (!order) _busy = true;
        _;
        if (!order) _busy = false;
    }

    modifier onlyNetwork() {
        if (msg.sender != network) revert NotAllowed();
        _;
    }

    constructor(address network_) {
        network = network_;
        emit NetworkChanged(network_);
    }

    // ----------------------------- signed orders -----------------------------

    /// What `signer` has to sign, as a personal message, so that anyone can hand in `order`: the call data of one of the
    /// functions below that a guest, a member of staff or a business may use.
    function orderHash(address signer, uint256 deadline, bytes calldata order) public view returns (bytes32) {
        return keccak256(abi.encode("TipTokens", block.chainid, address(this), nonces[signer], deadline, keccak256(order)));
    }

    /// Carries out a signed order once. The business pays its order fee: first to whoever sent the order in, for the gas, and
    /// all the rest to the miner of this block.
    function relay(address signer, uint256 deadline, bytes calldata order, uint8 v, bytes32 r, bytes32 s) external {
        uint256 start = gasleft();
        if (_busy) revert Busy();
        if (block.timestamp > deadline) revert BadDate();
        bytes32 h = keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", orderHash(signer, deadline, order)));
        if (signer == address(0) || ecrecover(h, v, r, s) != signer) revert BadSignature();
        nonces[signer]++;
        (_busy, _charged, _more) = (true, 0, 0);
        (bool ok, bytes memory out) = address(this).call(abi.encodePacked(order, signer));
        if (!ok) {
            assembly {
                revert(add(out, 32), mload(out))
            }
        }
        if (_charged == 0) revert NotAllowed(); // not a function for signed orders
        uint256 fee = _charge(_charged, signer);
        uint256 gas = (start - gasleft() + 41_000) * tx.gasprice; // what has been measured, and what comes before and after
        if (gas > fee) gas = fee;
        _send(msg.sender, gas);
        if (fee > gas) {
            if (gasleft() < 50_000) revert LowGas(); // nobody can keep the miner's part away by sending too little gas
            (ok,) = block.coinbase.call{value: fee - gas, gas: 10_000}("");
            if (!ok) {
                _business[_charged].fees += fee - gas;
                _business[_charged].feesPaid -= fee - gas;
            }
        }
        _busy = false;
    }

    /// Takes the order fee: from the expense share, then from free tokens in the vault. If a business has neither, its guests
    /// and staff can still finish what they have begun, as long as somebody sends their orders in at their own cost.
    function _charge(uint256 id, address signer) private returns (uint256 fee) {
        Business storage b = _business[id];
        fee = b.orderFee * (1 + _more);
        uint256 have = b.fees;
        uint256 tokens;
        if (have < fee) {
            uint256 centsNeeded = ((fee - have) * 100 + b.rate - 1) / b.rate;
            tokens = centsNeeded * CENT;
            if (tokens > b.vault) tokens = b.vault;
            b.vault -= tokens;
            have += tokens * b.rate / ONE;
            if (have < fee) fee = have;
        }
        b.fees = have - fee;
        b.feesPaid += fee;
        emit OrderPaid(id, signer, fee, tokens);
    }

    /// Who acts: the sender, or whoever signed the order that `relay` is carrying out.
    function _sender() private view returns (address who) {
        if (msg.sender != address(this)) return msg.sender;
        assembly {
            who := shr(96, calldataload(sub(calldatasize(), 20)))
        }
    }

    /// The business, if the one who acts is its manager.
    function _managed(uint256 id) private returns (Business storage b) {
        b = _business[id];
        if (_sender() != b.manager) revert NotAllowed();
        _charged = id;
    }

    /// What this key may do at the desk of a business. Its manager may do everything.
    function rightsOf(uint256 id, address who) public view returns (uint8) {
        address m = _business[id].manager;
        if (m == address(0)) return 0;
        if (who == m) return CAN_GIVE + CAN_SELL;
        return _desk[id][who].by == m ? _desk[id][who].rights : 0;
    }

    function _send(address to, uint256 tipx) private {
        (bool ok,) = to.call{value: tipx}("");
        if (!ok) revert TransferFailed();
    }

    // ------------------------- issuing tokens and the lock -------------------------

    /// Opens a business. Whoever sends TIPX along issues its first tokens at the same time: `tokens` at the given rate, and
    /// everything above that is the expense share.
    function openBusiness(Terms calldata t, uint256 tokens) external payable once onlyNetwork returns (uint256 id) {
        if (t.manager == address(0) || t.manager == address(this) || t.backer == address(0) || t.backer == address(this)) revert BadAddress();
        if (bytes(t.name).length == 0 || bytes(t.name).length > 80 || bytes(t.worth).length == 0 || bytes(t.worth).length > 20) revert BadText();
        if (t.rate == 0 || t.rate % 100 != 0 || t.rate > 1e24 || t.orderFee > t.rate) revert BadAmount();
        id = ++count;
        Business storage b = _business[id];
        (b.manager, b.backer, b.name, b.worth) = (t.manager, t.backer, t.name, t.worth);
        (b.rate, b.orderFee, b.dailyLimit) = (t.rate, t.orderFee, t.dailyLimit);
        emit BusinessOpened(id, t.manager, t.backer, t.name, t.worth, t.rate, t.orderFee);
        emit LimitChanged(id, t.dailyLimit);
        if (tokens != 0 || msg.value != 0) _issue(id, tokens);
    }

    /// The backer locks more TIPX for new tokens. What it sends above the rate is added to the expense share.
    function issue(uint256 id, uint256 tokens) external payable once {
        if (msg.sender != _business[id].backer) revert NotAllowed();
        _issue(id, tokens);
    }

    function _issue(uint256 id, uint256 tokens) private {
        Business storage b = _business[id];
        if (tokens % CENT != 0 || msg.value == 0) revert BadAmount();
        uint256 tipx = tokens * b.rate / ONE;
        if (msg.value < tipx) revert BadAmount();
        b.vault += tokens;
        if (tokens != 0) emit Issued(id, tokens, tipx);
        if (msg.value > tipx) {
            b.fees += msg.value - tipx;
            emit ExpensesAdded(id, msg.value - tipx);
        }
    }

    /// Takes tokens out of the vault for good and returns their TIPX to the backer. Tokens that guests or staff hold stay
    /// covered.
    function withdraw(uint256 id, uint256 tokens) external once {
        Business storage b = _business[id];
        address who = _sender();
        if (who != b.manager && who != b.backer) revert NotAllowed();
        _charged = id;
        if (tokens == 0 || tokens % CENT != 0) revert BadAmount();
        if (tokens > b.vault) revert NotEnough();
        b.vault -= tokens;
        uint256 tipx = tokens * b.rate / ONE;
        emit Withdrawn(id, tokens, tipx);
        _send(b.backer, tipx);
    }

    /// TIPX that is locked for the tokens of a business. The expense share comes on top of this.
    function locked(uint256 id) public view returns (uint256) {
        Business storage b = _business[id];
        return (b.vault + b.onCards + b.owed) * b.rate / ONE;
    }

    /// Someone else can take the lock over, for example the business itself from whoever lent it: the new backer pays the
    /// old one the full amount, expense share included.
    function offerLock(uint256 id, address next) external once {
        Business storage b = _managed(id);
        if (next == address(this)) revert BadAddress();
        b.nextBacker = next;
        emit BackerOffered(id, next);
    }

    function takeOverLock(uint256 id) external payable once {
        Business storage b = _business[id];
        if (msg.sender != b.nextBacker) revert NotAllowed();
        uint256 due = locked(id) + b.fees;
        if (msg.value < due) revert BadAmount();
        address old = b.backer;
        (b.backer, b.nextBacker) = (msg.sender, address(0));
        emit BackerChanged(id, msg.sender);
        _send(old, due);
        if (msg.value > due) _send(msg.sender, msg.value - due); // the amount changes with every order
    }

    /// Anyone can add to the expense share of a business. What is left of it one day returns to the backer.
    function addExpenses(uint256 id) external payable once {
        Business storage b = _business[id];
        if (b.manager == address(0)) revert NoSuchBusiness();
        if (msg.value == 0) revert BadAmount();
        b.fees += msg.value;
        emit ExpensesAdded(id, msg.value);
    }

    function takeExpenses(uint256 id, uint256 tipx) external once {
        Business storage b = _business[id];
        if (_sender() != b.backer) revert NotAllowed();
        _charged = id;
        if (tipx > b.fees) revert NotEnough();
        b.fees -= tipx;
        emit ExpensesTaken(id, tipx);
        _send(b.backer, tipx);
    }

    // --------------------------------- guests ---------------------------------

    /// The gift for a check-in. `stay` stands for the check-in, so it can bring a gift only once.
    function giveCard(uint256 id, address card, bytes32 stay, uint256 amount, uint64 until, uint8 use) external once {
        if (until <= block.timestamp || until > block.timestamp + 400 days) revert BadDate();
        Card storage c = _fill(id, card, amount, CAN_GIVE);
        if (stays[id][stay]) revert AlreadyGiven();
        _returnExpired(id, card, c);
        if (use == 0 || use > FOR_STAFF + FOR_ACTIVITIES || (c.left != 0 && c.use != use)) revert WrongCard();
        stays[id][stay] = true;
        c.left += amount;
        c.use = use;
        if (until > c.until) c.until = until;
        emit CardGiven(id, card, stay, amount, c.until, use);
    }

    /// The desk sells tokens to a guest, who pays for them there.
    function sell(uint256 id, address card, uint256 amount) external once {
        _fill(id, card, amount, CAN_SELL).bought += amount;
        emit Sold(id, card, _sender(), amount);
    }

    /// Moves tokens from the vault to a card.
    function _fill(uint256 id, address card, uint256 amount, uint8 right) private returns (Card storage c) {
        if (rightsOf(id, _sender()) & right == 0) revert NotAllowed();
        _charged = id;
        Business storage b = _business[id];
        if (b.stopped) revert IsStopped();
        if (amount == 0 || amount % CENT != 0) revert BadAmount();
        if (amount > b.vault) revert NotEnough();
        c = cards[card];
        if (card == address(0) || (c.id != 0 && c.id != id)) revert BadAddress();
        uint32 day = uint32(block.timestamp / 1 days);
        if (b.day != day) (b.day, b.today) = (day, 0);
        b.today += amount;
        if (b.today > b.dailyLimit) revert OverDailyLimit();
        b.vault -= amount;
        if (b.fees + b.vault * b.rate / ONE < RESERVE * b.orderFee) revert ExpensesLow();
        b.onCards += amount;
        c.id = id;
    }

    /// Returns what is left of the gifts on a card to the vault. The business can do this at any time, for example when the
    /// wrong person has claimed them, and anyone can do it once they have expired. Tokens that the guest has bought stay.
    function closeCard(address card) external once {
        Card storage c = cards[card];
        uint256 id = c.id;
        if (id == 0 || (rightsOf(id, _sender()) & CAN_GIVE == 0 && block.timestamp <= c.until)) revert NotAllowed();
        _charged = id;
        if (c.left == 0) revert NotEnough();
        _returnGifts(id, card, c);
    }

    /// The guest gets a new key, for example because somebody else has seen the link to the old one. Everything on the card
    /// moves to the new one.
    function moveCard(address to) external once {
        address from = _sender();
        Card storage f = cards[from];
        Card storage t = cards[to];
        uint256 id = f.id;
        _charged = id;
        if (id == 0 || to == address(0) || to == from || (t.id != 0 && t.id != id)) revert BadAddress();
        _returnExpired(id, from, f);
        _returnExpired(id, to, t);
        uint256 left = f.left;
        uint256 amount = left + f.bought;
        if (amount == 0) revert NotEnough();
        if (left != 0) {
            if (t.left != 0 && t.use != f.use) revert WrongCard();
            (t.left, t.use, f.left) = (t.left + left, f.use, 0);
            if (f.until > t.until) t.until = f.until;
        }
        (t.id, t.bought, f.bought) = (id, t.bought + f.bought, 0);
        emit CardMoved(id, from, to, amount);
    }

    function _returnExpired(uint256 id, address card, Card storage c) private {
        if (c.left != 0 && block.timestamp > c.until) _returnGifts(id, card, c);
    }

    function _returnGifts(uint256 id, address card, Card storage c) private {
        uint256 left = c.left;
        c.left = 0;
        _toVault(id, left);
        emit CardClosed(id, card, left);
    }

    function _toVault(uint256 id, uint256 amount) private {
        Business storage b = _business[id];
        b.onCards -= amount;
        b.vault += amount;
        if (b.day == uint32(block.timestamp / 1 days)) b.today -= amount < b.today ? amount : b.today;
    }

    /// Takes `amount` off the card of whoever acts: gifts first, if they are still good for this, then tokens that were bought.
    function _takeOff(uint256 amount, uint8 use) private returns (uint256 id, address card, uint256 gift) {
        card = _sender();
        Card storage c = cards[card];
        id = c.id;
        _charged = id;
        gift = block.timestamp <= c.until && c.use & use != 0 ? c.left : 0;
        if (amount > gift + c.bought) {
            if (amount > c.left + c.bought) revert NotEnough();
            if (block.timestamp > c.until) revert CardExpired();
            revert WrongCard();
        }
        if (amount == 0 || amount % CENT != 0 || (amount < ONE && amount != gift + c.bought)) revert BadAmount(); // no order fees for crumbs
        if (_business[id].stopped) revert IsStopped();
        if (gift > amount) gift = amount;
        c.left -= gift;
        c.bought -= amount - gift;
        _business[id].onCards -= amount;
    }

    /// The card gives to the whole team (address zero) or to one person on the team.
    function give(address who, uint256 amount) external once {
        (uint256 id, address card,) = _takeOff(amount, FOR_STAFF);
        Business storage b = _business[id];
        b.owed += amount;
        if (who == address(0)) {
            if (b.active == 0) revert EmptyTeam();
            b.perPerson += amount / b.active;
            emit GivenToTeam(id, card, amount, b.active);
        } else {
            Person storage p = _person[id][who];
            if (!p.active) revert NoSuchPerson();
            p.personal += amount;
            emit GivenToPerson(id, card, who, amount);
        }
    }

    /// The card pays at an activity.
    function spend(uint256 activity, uint256 amount) external once {
        (uint256 id, address card, uint256 gift) = _takeOff(amount, FOR_ACTIVITIES);
        if (activity >= _activities[id].length) revert NoSuchActivity();
        Activity storage a = _activities[id][activity];
        if (!a.open) revert NoSuchActivity();
        if (a.price != 0 && amount % a.price != 0) revert BadAmount();
        Visit storage v = visits[card][activity];
        (v.gift, v.bought) = (v.gift + uint128(gift), v.bought + uint128(amount - gift));
        Business storage b = _business[id];
        if (a.partner == address(0)) {
            b.vault += amount;
        } else {
            b.owed += amount;
            _person[id][a.partner].personal += amount;
        }
        emit Spent(id, card, activity, amount);
    }

    /// An activity did not take place, so the guest gets the tokens back: first those that were bought, then the gift, which
    /// stays good for at least two more days.
    function refund(uint256 id, address card, uint256 activity, uint256 amount) external once {
        Business storage b = _managed(id);
        Card storage c = cards[card];
        if (c.id != id || activity >= _activities[id].length) revert NoSuchActivity();
        if (amount == 0 || amount % CENT != 0) revert BadAmount();
        Visit storage v = visits[card][activity];
        uint256 bought = amount < v.bought ? amount : v.bought;
        uint256 gift = amount - bought;
        address partner = _activities[id][activity].partner;
        if (gift > v.gift || amount > (partner == address(0) ? b.vault : _person[id][partner].personal)) revert NotEnough();
        if (partner == address(0)) {
            b.vault -= amount;
        } else {
            _person[id][partner].personal -= amount;
            b.owed -= amount;
        }
        (v.gift, v.bought) = (v.gift - uint128(gift), v.bought - uint128(bought));
        b.onCards += amount;
        c.bought += bought;
        c.left += gift;
        if (gift != 0 && c.until < block.timestamp + 2 days) c.until = uint64(block.timestamp + 2 days);
        emit Refunded(id, card, activity, amount);
    }

    // -------------------------------- activities --------------------------------

    /// @param partner Zero if the business runs the activity itself. Otherwise the company that runs it; it collects the tokens
    ///                and gets its money from the business, like a member of staff.
    /// @param price Tokens for one visit, or zero for any amount.
    function addActivity(uint256 id, string calldata name, uint256 price, address partner) external once {
        Business storage b = _managed(id);
        if (b.stopped) revert IsStopped();
        if (bytes(name).length == 0 || bytes(name).length > 80) revert BadText();
        if (price % CENT != 0) revert BadAmount();
        if (_activities[id].length >= MAX_LIST) revert TooMany();
        if (partner != address(0)) {
            Person storage p = _person[id][partner];
            if (partner == address(this) || p.active) revert BadAddress();
            p.partner = true;
            _list(id, partner, p);
        }
        _activities[id].push(Activity(true, partner, price, name));
        emit ActivityChanged(id, _activities[id].length - 1, partner, price, true, name);
    }

    function setActivity(uint256 id, uint256 activity, uint256 price, bool open) external once {
        _managed(id);
        if (activity >= _activities[id].length) revert NoSuchActivity();
        if (price % CENT != 0) revert BadAmount();
        Activity storage a = _activities[id][activity];
        (a.price, a.open) = (price, open);
        emit ActivityChanged(id, activity, a.partner, price, open, a.name);
    }

    // ---------------------------------- staff ----------------------------------

    function _list(uint256 id, address who, Person storage p) private {
        if (p.listed) return;
        p.listed = true;
        _people[id].push(who);
    }

    /// Settles what this person has received from gifts for the team so far.
    function _settle(uint256 id, address who) private returns (Person storage p) {
        p = _person[id][who];
        uint256 now_ = _business[id].perPerson;
        if (p.active) p.shared += now_ - p.seen;
        p.seen = now_;
    }

    function addStaff(uint256 id, address who) external once {
        _managed(id);
        if (_business[id].stopped) revert IsStopped();
        if (_person[id][who].active) revert AlreadyOnTeam();
        _add(id, who);
    }

    function _add(uint256 id, address who) private {
        Person storage p = _settle(id, who);
        if (who == address(0) || who == address(this) || p.partner) revert BadAddress();
        p.active = true;
        _business[id].active++;
        _list(id, who, p);
        emit StaffChanged(id, who, true);
    }

    /// Someone who leaves keeps everything received so far and can still ask for the money.
    function removeStaff(uint256 id, address who) external once {
        _managed(id);
        _remove(id, who);
    }

    function leave(uint256 id) external once {
        _charged = id;
        _remove(id, _sender());
    }

    function _remove(uint256 id, address who) private {
        Person storage p = _settle(id, who);
        if (!p.active) revert NoSuchPerson();
        p.active = false;
        _business[id].active--;
        emit StaffChanged(id, who, false);
    }

    /// For a phone that is lost together with its link. The new phone takes the place of the old one at once, so new tokens
    /// arrive there. What the old phone had can follow after 7 days, unless its owner refuses from the old phone.
    function replaceStaff(uint256 id, address from, address to) external once {
        _managed(id);
        Person storage p = _person[id][from];
        Person storage t = _person[id][to];
        if (!p.listed || from == to) revert NoSuchPerson();
        if (p.partner) {
            if (to == address(0) || to == address(this) || t.active) revert BadAddress();
            t.partner = true;
            _list(id, to, t);
            Activity[] storage l = _activities[id];
            for (uint256 i; i < l.length; i++) if (l[i].partner == from) l[i].partner = to;
        } else {
            if (p.active) _remove(id, from);
            if (!t.active) {
                if (_business[id].stopped) revert IsStopped();
                _add(id, to);
            }
        }
        (p.movingTo, p.movingAt) = (to, uint64(block.timestamp + MOVE_WAIT));
        emit MoveAsked(id, from, to);
    }

    function refuseMove(uint256 id) external once {
        address who = _sender();
        Person storage p = _person[id][who];
        _charged = id;
        if (p.movingAt == 0) revert NothingToPay();
        (p.movingTo, p.movingAt) = (address(0), 0);
        emit MoveAsked(id, who, address(0));
    }

    /// Anyone can finish a move that is due. An open claim starts anew on the new phone.
    function finishMove(uint256 id, address from) external once {
        Person storage f = _person[id][from];
        address to = f.movingTo;
        if (f.movingAt == 0 || f.active) revert NoSuchPerson();
        if (block.timestamp < f.movingAt) revert TooEarly();
        _charged = id;
        Person storage t = _settle(id, to);
        t.shared += f.shared + f.claim;
        t.personal += f.personal;
        (f.shared, f.personal, f.claim) = (0, 0, 0);
        (f.claimedAt, f.saidPaidAt, f.movingTo, f.movingAt) = (0, 0, address(0), 0);
        emit Moved(id, from, to);
    }

    /// Pay day: the business says, in one order, that it has handed these people the money for everything they have. Each of them
    /// confirms or denies it.
    function pay(uint256 id, address[] calldata who) external once {
        _managed(id);
        if (who.length == 0) revert NothingToPay();
        _more = (who.length - 1) / 2;
        for (uint256 i; i < who.length; i++) {
            Person storage p = _ask(id, who[i]);
            if (p.claim == 0) revert NothingToPay();
            p.saidPaidAt = uint64(block.timestamp);
            emit SaidPaid(id, who[i]);
        }
    }

    /// Someone who does not want to wait for pay day asks for the money. The business has 30 days.
    function claim(uint256 id) external once {
        address who = _sender();
        _charged = id;
        if (_person[id][who].claim != 0) revert AlreadyWaiting();
        if (_ask(id, who).claim == 0) revert NothingToPay();
    }

    /// Everything in whole hundredths is now waiting for money. If something was waiting already, its 30 days go on.
    function _ask(uint256 id, address who) private returns (Person storage p) {
        p = _settle(id, who);
        uint256 all = p.shared + p.personal;
        uint256 rest = all % CENT;
        if (all == rest) return p;
        if (p.claim == 0) p.claimedAt = uint64(block.timestamp);
        (p.claim, p.shared, p.personal) = (p.claim + all - rest, rest, 0);
        emit Claimed(id, who, all - rest);
    }

    /// "I have received my money." This is the receipt of the business, and the tokens go back to its vault.
    function confirmPaid(uint256 id) external once {
        _paid(id, _sender());
    }

    /// "I have not received the money." The 30 days go on.
    function denyPaid(uint256 id) external once {
        address who = _sender();
        _charged = id;
        if (_person[id][who].saidPaidAt == 0) revert NothingToPay();
        _person[id][who].saidPaidAt = 0;
        emit Denied(id, who);
    }

    /// Whoever has neither confirmed nor denied a payment for 30 days counts as paid.
    function closePaid(uint256 id, address who) external once {
        uint256 said = _person[id][who].saidPaidAt;
        if (said == 0 || block.timestamp < said + WAIT) revert TooEarly();
        _paid(id, who);
    }

    function _paid(uint256 id, address who) private {
        uint256 amount = _closeClaim(id, who);
        _business[id].vault += amount;
        emit Paid(id, who, amount);
    }

    /// 30 days have passed without money: the locked TIPX now belongs to the person who has been waiting.
    function takeLocked(uint256 id, address to) external once {
        address who = _sender();
        Person storage p = _person[id][who];
        if (p.claim != 0 && (p.saidPaidAt != 0 || block.timestamp < p.claimedAt + WAIT)) revert TooEarly(); // a payment has to be denied first
        if (to == address(0)) revert BadAddress();
        uint256 amount = _closeClaim(id, who);
        uint256 tipx = amount * _business[id].rate / ONE;
        emit TakenFromLock(id, who, to, amount, tipx);
        _send(to, tipx);
    }

    function _closeClaim(uint256 id, address who) private returns (uint256 amount) {
        Person storage p = _person[id][who];
        _charged = id;
        amount = p.claim;
        if (amount == 0) revert NothingToPay();
        (p.claim, p.claimedAt, p.saidPaidAt) = (0, 0, 0);
        _business[id].owed -= amount;
    }

    // --------------------------------- control ---------------------------------

    /// A desk is a key that acts for the business: the one that hands out the gifts for check-ins, or the login of somebody at
    /// the reception who sells tokens. Without rights it is gone.
    function setDesk(uint256 id, address who, uint8 rights) external once {
        Business storage b = _managed(id);
        if (who == address(0) || who == b.manager || rights > CAN_GIVE + CAN_SELL) revert BadAddress();
        Desk storage d = _desk[id][who];
        address[] storage list = _desks[id];
        bool was = d.by == b.manager;
        if (rights != 0 && !was) {
            if (list.length >= MAX_LIST) revert TooMany();
            list.push(who);
        } else if (rights == 0 && was) {
            uint256 i;
            while (list[i] != who) i++;
            list[i] = list[list.length - 1];
            list.pop();
        }
        (d.by, d.rights) = rights == 0 ? (address(0), 0) : (b.manager, rights);
        emit DeskChanged(id, who, rights);
    }

    /// The new manager has to accept, so a mistyped address can never take over. Address zero withdraws an offer, and also a
    /// recovery that the network has started.
    function offerManager(uint256 id, address next) external once {
        Business storage b = _managed(id);
        (b.next, b.nextFrom) = (next, uint64(block.timestamp));
        emit ManagerOffered(id, next, b.nextFrom);
    }

    /// For a business that has lost its key. The present manager has 30 days to refuse.
    function recoverManager(uint256 id, address next) external once onlyNetwork {
        Business storage b = _business[id];
        if (b.manager == address(0)) revert NoSuchBusiness();
        (b.next, b.nextFrom) = (next, uint64(block.timestamp + WAIT));
        emit ManagerOffered(id, next, b.nextFrom);
    }

    /// The desks belonged to the previous manager and end with it.
    function acceptManager(uint256 id) external once {
        Business storage b = _business[id];
        address who = _sender();
        if (who != b.next || who == address(0)) revert NotAllowed();
        if (block.timestamp < b.nextFrom) revert TooEarly();
        _charged = id;
        address[] storage list = _desks[id];
        while (list.length > 0) {
            address d = list[list.length - 1];
            delete _desk[id][d];
            list.pop();
            emit DeskChanged(id, d, 0);
        }
        (b.manager, b.next) = (who, address(0));
        emit ManagerChanged(id, who);
    }

    /// Set by those who carry the risk: the backer or the network.
    function setDailyLimit(uint256 id, uint256 dailyLimit) external once {
        Business storage b = _business[id];
        if (b.manager == address(0) || (msg.sender != b.backer && msg.sender != network)) revert NotAllowed();
        b.dailyLimit = dailyLimit;
        emit LimitChanged(id, dailyLimit);
    }

    /// The network can make orders cheaper for a business, for example when TIPX is worth more. It can never raise the fee that
    /// the business agreed to when its tokens were issued.
    function lowerOrderFee(uint256 id, uint256 orderFee) external once onlyNetwork {
        Business storage b = _business[id];
        if (orderFee >= b.orderFee) revert BadAmount();
        b.orderFee = orderFee;
        emit OrderFeeLowered(id, orderFee);
    }

    function setStopped(uint256 id, bool stopped) external once onlyNetwork {
        Business storage b = _business[id];
        if (b.manager == address(0)) revert NoSuchBusiness();
        b.stopped = stopped;
        emit Stopped(id, stopped);
    }

    function offerNetwork(address next) external once onlyNetwork {
        nextNetwork = next;
        emit NetworkOffered(next);
    }

    function acceptNetwork() external once {
        if (msg.sender != nextNetwork || msg.sender == address(0)) revert NotAllowed();
        (network, nextNetwork) = (msg.sender, address(0));
        emit NetworkChanged(msg.sender);
    }

    // ---------------------------------- views ----------------------------------

    function business(uint256 id) external view returns (Business memory) {
        return _business[id];
    }

    function desks(uint256 id) external view returns (address[] memory) {
        return _desks[id];
    }

    function activities(uint256 id) external view returns (Activity[] memory) {
        return _activities[id];
    }

    function person(uint256 id, address who) public view returns (PersonInfo memory x) {
        x = PersonInfo(who, _person[id][who]);
        if (x.data.active) x.data.shared += _business[id].perPerson - x.data.seen;
    }

    /// Everyone who is or was on the team, and the partners, in pages.
    function people(uint256 id, uint256 from, uint256 n) external view returns (PersonInfo[] memory list, uint256 total) {
        total = _people[id].length;
        if (from > total) from = total;
        if (n > total - from) n = total - from;
        list = new PersonInfo[](n);
        for (uint256 i; i < n; i++) list[i] = person(id, _people[id][from + i]);
    }
}
