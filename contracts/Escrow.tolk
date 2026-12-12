
struct (0x00000001) CreateDeal {
    recipient: address,
    deadline: uint32,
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

fun onInternalMessage(_in: InMessage) {
}
