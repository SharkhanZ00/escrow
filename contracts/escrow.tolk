import "messages"

const STATE_ACTIVE: uint8 = 0;
const STATE_DISPUTED: uint8 = 1;
const STATE_PAID: uint8 = 2;
const STATE_REFUND_REQUESTED: uint8 = 3;

const MIN_DEAL_AMOUNT: coins = 1_000_000_000;
const MIN_DEADLINE_DELTA: uint32 = 3600;
const DISPUTE_LONG = 604_800; //7 days

struct Deal {
    sender: address,
    recipient: address,
    amount: coins,
    fee: coins,
    state: uint8,
    deadline: uint32,
    refund_spin: bool,
}

struct Storage {
    arbiter: address,
    treasury: address,
    fee_bps: uint32,       // fee in santipercent
    deal_counter: uint32,  // last id
    fees_acc: coins,       // fees accumulator
    deals: map<uint32, Deal>,
}

fun Storage.load(): Storage {
    return Storage.fromCell(contract.getData());
}

fun Storage.save(self) {
    contract.setData(self.toCell());
}

contract Escrow {
    version: "0.1"
    description: "Escrow: deposit, confirm, claim, refund, dispute, arbitrate"
    storage: Storage
}

get fun dealCount(): uint32 { return Storage.load().deal_counter; }
get fun feesAccumulated(): coins { return Storage.load().fees_acc; }
get fun arbiterAddress(): address { return Storage.load().arbiter; }
get fun treasuryAddress(): address { return Storage.load().treasury; }

/*get fun getDeal(id: uint32): Deal? {
    val storage = Storage.load();
    val cellOpt = udictGetRef(storage.deals, id);
    if (cellOpt == null) { return null; }
    return Deal.fromCell(cellOpt!);
}*/

fun onInternalMessage(in: InMessage) {

    if (in.body.isEmpty()) {
        return;
    }

    var storage = Storage.load();
    val op = lazy IncomingMessages.fromSlice(in.body);

    match (op) {
        CreateDeal => { storage.handleCreateDeal(op, in.valueCoins, in.senderAddress); }
        EscrowConfirm => { storage.handleConfirm(op, in.senderAddress); }
        ClaimAfterDeadline => { storage.handleClaim(op, in.senderAddress); }
        RefundRequest => { storage.handleRefundRequest(op, in.senderAddress); }
        RefundConfirm => { storage.handleRefundConfirm(op, in.senderAddress); }
        Dispute => { storage.handleDispute(op, in.senderAddress); }
        Arbitrate => { storage.handleArbitrate(op, in.senderAddress); }
        DisputeAutoResolve => { storage.handleDisputeAutoResolve(op, in.senderAddress); }
        WithdrawFees => { storage.handleWithdrawFees(in.senderAddress); }
        else => { throw INVALID_OPERATION; }
    }
    storage.save();
}

fun Storage.handleCreateDeal(mutate self, msg: CreateDeal, value: coins, sender: address) {

    assert(value >= MIN_DEAL_AMOUNT) throw AMOUNT_LESS_MIN;
    assert(msg.deadline > blockchain.now() + MIN_DEADLINE_DELTA) throw DEADLINE_TOO_SHORT;

    val fee = value * self.fee_bps / 10_000;

    val deal_id = self.deal_counter;
    self.deal_counter += 1;
    val deal = Deal {
        sender: sender,
        recipient: msg.recipient,
        amount: value,
        fee: fee,
        state: STATE_ACTIVE,
        deadline: msg.deadline,
        refund_spin: false,
    };
    self.deals.set(deal_id, deal);

    val reply = createMessage({
        bounce: BounceMode.NoBounce,
        value: grams("0.05"),
        dest: sender,
        body: CreateDealResponse {
            query_id: msg.query_id,
            deal_id: deal_id,
        }
    });
    reply.send(SEND_MODE_REGULAR);
}

fun Storage.getDealOrThrow(self, deal_id: uint32): Deal {
    val dealRef = self.deals.get(deal_id);
    assert( dealRef.isFound ) throw INVALID_DEAL_ID;
    return dealRef.loadValue();
}

fun Storage.handleConfirm(mutate self, msg: EscrowConfirm, sender: address) {

    val deal = self.getDealOrThrow(msg.deal_id);

    assert( deal.sender == sender ) throw NOT_SENDER_IN_CONFIRM;
    assert( deal.state == STATE_ACTIVE ) throw DEAL_IS_NOT_ACTIVE;
    assert( deal.deadline > blockchain.now()) throw DEAL_FIRED;

    self.fees_acc += deal.fee;
    self.deals.delete(msg.deal_id);

    var confirm = createMessage({
        dest: deal.recipient,
        value: deal.amount - deal.fee - grams("0.05"),
        bounce: BounceMode.NoBounce,
    });
    confirm.send(SEND_MODE_REGULAR);
}

fun Storage.handleClaim(mutate self, op: ClaimAfterDeadline, sender: address ) {

    val deal = self.getDealOrThrow(op.deal_id);

    assert( deal.sender == sender ) throw NOT_SENDER_IN_CLAIM;
    assert( deal.state == STATE_ACTIVE ) throw DEAL_IS_NOT_ACTIVE;
    assert( deal.deadline <= blockchain.now() ) throw DEAL_WAITS_CONFIRM;

    self.fees_acc += deal.fee;
    self.deals.delete(op.deal_id);

    val claim = createMessage({
        dest: deal.sender,
        value: deal.amount - deal.fee - grams("0.05"),
        bounce: BounceMode.NoBounce,
    });
    claim.send(SEND_MODE_REGULAR);
}

fun Storage.handleRefundRequest(mutate self, op: RefundRequest, sender: address) {

    var deal = self.getDealOrThrow(op.deal_id);

    assert( deal.recipient == sender || deal.sender == sender  ) throw NOT_RECIPIENT_IN_REQUEST;
    assert( deal.state == STATE_ACTIVE ) throw DEAL_IS_NOT_ACTIVE;
    assert( deal.deadline > blockchain.now() ) throw DEAL_WAITS_CONFIRM;

    deal.state = STATE_REFUND_REQUESTED;
    deal.refund_spin = deal.recipient == sender;
    self.deals.set(op.deal_id, deal);

    val claim = createMessage({
        dest: deal.sender,
        value: grams("0.005"),
        bounce: BounceMode.NoBounce,
        body: "Refund requested"
    });
    claim.send(SEND_MODE_REGULAR);
}

fun Storage.handleRefundConfirm(mutate self, op: RefundConfirm, sender: address) {

    var deal = self.getDealOrThrow(op.deal_id);

    assert( ( deal.refund_spin == false && deal.sender == sender ) || ( deal.refund_spin == true && deal.recipient == sender ) ) throw NOT_SENDER_IN_CONFIRM;
    assert( deal.state == STATE_REFUND_REQUESTED ) throw DEAL_IS_NOT_ACTIVE;

    self.fees_acc += deal.fee;
    self.deals.delete(op.deal_id);

    val confirm = createMessage({
        dest: deal.sender,
        value: deal.amount - deal.fee - grams("0.05"),
        bounce: BounceMode.NoBounce,
    });
    confirm.send(SEND_MODE_REGULAR);
}

fun Storage.handleDispute(mutate self, op: Dispute, sender: address) {

    var deal = self.getDealOrThrow(op.deal_id);

    assert( deal.recipient == sender || deal.sender == sender ) throw STRANGER_IN_DISPUTE;
    assert( deal.state == STATE_ACTIVE ) throw DEAL_IS_NOT_ACTIVE;
    assert( deal.deadline > blockchain.now() ) throw DEAL_FIRED;

    deal.state = STATE_DISPUTED;
    deal.deadline = blockchain.now() + DISPUTE_LONG;
    self.deals.set(op.deal_id, deal);

    val otherSide = deal.sender == sender ? deal.recipient : deal.sender;

    val disputed = createMessage({
        dest: otherSide,
        value: grams("0.005"),
        bounce: BounceMode.NoBounce,
        body: "Deal disputed"
    });
    disputed.send(SEND_MODE_REGULAR);
}

fun Storage.handleArbitrate(mutate self, op: Arbitrate, sender: address) {

    var deal = self.getDealOrThrow(op.deal_id);

    assert( self.arbiter == sender ) throw NOT_ARBITER;
    assert( op.decision == DECISION_PAY || op.decision == DECISION_REFUND ) throw INVALID_OPERATION;
    assert( deal.state == STATE_DISPUTED ) throw DEAL_IS_NOT_ACTIVE;

    val receiver = op.decision == DECISION_PAY ? deal.recipient : deal.sender;
    self.fees_acc += deal.fee;
    self.deals.delete(op.deal_id);

    var decision = createMessage({
        dest: receiver,
        value: deal.amount - deal.fee - grams("0.05"),
        bounce: BounceMode.NoBounce,
    });
    decision.send(SEND_MODE_REGULAR);

    val otherSide = op.decision != DECISION_PAY ? deal.recipient : deal.sender;
    val notice = createMessage({
        dest: otherSide,
        value: grams("0.005"),
        bounce: BounceMode.NoBounce,
        body: "You lose dispute"
    });
    notice.send(SEND_MODE_REGULAR);
}

fun Storage.handleDisputeAutoResolve(mutate self, op: DisputeAutoResolve, sender: address) {

    val deal = self.getDealOrThrow(op.deal_id);

    assert( deal.recipient == sender || deal.sender == sender ) throw STRANGER_IN_DISPUTE;
    assert( deal.state == STATE_DISPUTED ) throw INVALID_OPERATION;
    assert( deal.deadline <= blockchain.now() ) throw DISPUTE_TIMEOUT_LIVE;


    self.fees_acc += deal.fee;
    self.deals.delete(op.deal_id);

    val claim = createMessage({
        dest: deal.sender,
        value: deal.amount - deal.fee - grams("0.05"),
        bounce: BounceMode.NoBounce,
    });
    claim.send(SEND_MODE_REGULAR);
}

fun Storage.handleWithdrawFees(mutate self, sender: address) {

    assert( self.treasury == sender  ) throw STRANGER_ON_WITHDRAW;
    assert( self.fees_acc > 0 ) throw NOTHING_TO_WITHDRAW;

    val fees = self.fees_acc;
    self.fees_acc  = 0;

    val withdraw = createMessage({
        dest: sender,
        value: fees,
        bounce: BounceMode.NoBounce,
    });
    withdraw.send(SEND_MODE_REGULAR);
}
