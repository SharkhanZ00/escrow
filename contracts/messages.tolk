
struct (0x00000001) CreateDeal {
    query_id: uint64,
    recipient: address,
    deadline: uint32,
    amount: coins,
}

struct (0x00000002) EscrowConfirm {
    deal_id: uint32,
}

struct (0x00000003) ClaimAfterDeadline {
    deal_id: uint32,
}

struct (0x00000004) RefundRequest {
    deal_id: uint32,
}

struct (0x00000005) RefundConfirm {
    deal_id: uint32,
}

struct (0x00000006) Dispute {
    deal_id: uint32,
}

struct (0x00000007) Arbitrate {
    deal_id: uint32,
    decision: uint8,
}

struct (0x00000008) DisputeAutoResolve {
    deal_id: uint32,
}

struct (0x00000009) WithdrawFees {
}

struct (0x0000000A) CreateDealResponse {
    query_id: uint64,
    deal_id: uint32,
}

type IncomingMessages = CreateDeal | EscrowConfirm | ClaimAfterDeadline | RefundRequest
        | RefundConfirm | Dispute | Arbitrate | DisputeAutoResolve | WithdrawFees;

const INVALID_OPERATION     = 0x1001;
const AMOUNT_LESS_MIN       = 0x1002;
const DEADLINE_TOO_SHORT    = 0x1003;
const INVALID_DEAL_ID       = 0x1004;
const DEAL_IS_NOT_ACTIVE    = 0x1005;
const DEAL_FIRED            = 0x1006;
const NOT_SENDER_IN_CONFIRM = 0x1007;
const NOT_SENDER_IN_CLAIM   = 0x1008;
const DEAL_WAITS_CONFIRM    = 0x1009;
const NOT_RECIPIENT_IN_REQUEST= 0x1010;
const STRANGER_IN_DISPUTE   = 0x1011;
const NOT_ARBITER           = 0x1012;
const DISPUTE_TIMEOUT_LIVE  = 0x1013;
const STRANGER_ON_WITHDRAW  = 0x1014;
const NOTHING_TO_WITHDRAW   = 0x1015;

const DECISION_PAY          = 0;
const DECISION_REFUND       = 1;
