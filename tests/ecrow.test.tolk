import "@acton/emulation/network"
import "@acton/emulation/testing"
import "@acton/testing/expect"
import "@acton/types/transaction"
import "@acton/env"
import "@acton/testing/fuzz"

import "@contracts/messages"
import "@wrappers/Escrow.gen"

get fun `test just deploy`() {
    val (constract, _, _, _, _, _) = setupTest();
}


fun setupTest(): (Escrow, Treasury, Treasury, Treasury, Treasury, Treasury) {
    val deployer = testing.treasury("deployer");
    val arbiter = testing.treasury("arbiter");
    val treasury = testing.treasury("treasury");
    val alice = testing.treasury("alice");
    val bob = testing.treasury("bob");

    val contract = Escrow.fromStorage({
        arbiter: arbiter.address,
        treasury: treasury.address,
        fee_bps: 10,       // fee in santipercent
        deal_counter: 0,  // last id
        fees_acc: 0,       // fees accumulator
        deals: [],
    });
    val res = contract.deploy(deployer.address, { value: grams("0.05") });
    expect(res).toHaveSuccessfulDeploy({
        to: contract.address,
    });

    return (contract, deployer, arbiter, treasury, alice, bob);
}

fun deploy( escrow: Escrow, alice: Treasury, bob: Treasury ) {
    val create = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("1"),
        dest:   escrow.address,
        body:   CreateDeal {
            query_id: 42,
            recipient: bob.address,
            deadline: blockchain.now() + 3601,
        },
    });

    val res0 = net.send(alice.address, create);
    expect(res0).toHaveSuccessfulTx({ to: escrow.address });
    val response = res0.findTransaction<CreateDealResponse>({
        from: escrow.address,
        to: alice.address,
    });
    expect(response).toBeNotNull();

    val body = response!.loadBody<CreateDealResponse>();
    expect(body.query_id).toEqual(42);
    expect(body.deal_id).toEqual(0);
}

get fun `test happy pass`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val confirm = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   EscrowConfirm {
            deal_id: 0,
        },
    });

    val before = testing.getAccountBalance(bob.address);

    val res1 = net.send(alice.address, confirm);
    expect(res1).toHaveSuccessfulTx({ to: escrow.address });

    val after = testing.getAccountBalance(bob.address);
    expect(after).toBeGreater(before + grams("1") - grams("0.1"));
}

struct Empty { value: uint32 }

get fun `test wrong operation`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val confirm = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Empty { value: 20000 },
    });

    val res1 = net.send(alice.address, confirm);
    expect(res1).toHaveFailedTx({exitCode: INVALID_OPERATION,})
}

get fun `test less then minimal`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    val create = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.999"),
        dest:   escrow.address,
        body:   CreateDeal {
            query_id: 42,
            recipient: bob.address,
            deadline: blockchain.now() + 3601,
        },
    });

    val res0 = net.send(alice.address, create);
    expect(res0).toHaveFailedTx({exitCode: AMOUNT_LESS_MIN,})
}

get fun `test too short deadline`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    val times = [ blockchain.now() + 3600, blockchain.now(), blockchain.now() + 128 ];

    var i = 0;
    while(i < times.size()) {
        val create = createMessage({
            bounce: BounceMode.NoBounce,
            value:  grams("1.1"),
            dest:   escrow.address,
            body:   CreateDeal {
                query_id: 42,
                recipient: bob.address,
                deadline: times.get(i),
            },
        });

        val res0 = net.send(alice.address, create);
        expect(res0).toHaveFailedTx({exitCode: DEADLINE_TOO_SHORT,});
        i += 1;
    }
}

get fun `test invalid deal identify`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val confirm = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   EscrowConfirm {
            deal_id: 128,
        },
    });

    val res1 = net.send(alice.address, confirm);
    expect(res1).toHaveFailedTx({exitCode: INVALID_DEAL_ID,});
}

fun invalidAddressee<Operation>(op: Operation, escrow: Escrow, adressees: array<Treasury>, errorCode: int32) {
    var i = 0;
    while( i < adressees.size() ) {
        val confirm = createMessage({
            bounce: BounceMode.NoBounce,
            value:  grams("0.05"),
            dest:   escrow.address,
            body: op,
        });

        val res1 = net.send(adressees.get(i).address, confirm);
        expect(res1).toHaveFailedTx({exitCode: errorCode,});
        i += 1;
    }
}

get fun `test wrong confirmators`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    invalidAddressee<EscrowConfirm>( EscrowConfirm { deal_id: 0, }, escrow, [ bob, treasury ], NOT_SENDER_IN_CONFIRM )
}

fun invalidDeadlines<Operation>(op: Operation, escrow: Escrow, alice: Treasury, timestamps: array<uint32>, errorCode: int32) {
    var i = 0;
    while( i < timestamps.size() ) {
        val confirm = createMessage({
            bounce: BounceMode.NoBounce,
            value:  grams("0.05"),
            dest:   escrow.address,
            body: op,
        });

        testing.setNow(timestamps.get(i));

        val res1 = net.send(alice.address, confirm);
        expect(res1).toHaveFailedTx({exitCode: errorCode,});
        i += 1;
    }
}

get fun `test deadline exceeded`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    invalidDeadlines<EscrowConfirm>( EscrowConfirm { deal_id: 0, }, escrow, alice, [ blockchain.now() + 3601, blockchain.now() + 36000 ], DEAL_FIRED );
}

fun checkVsDispute<Operation>(op: Operation, escrow: Escrow, alice: Treasury) {
    val dispute = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Dispute {
            deal_id: 0,
        },
    });

    val res1 = net.send(alice.address, dispute);
    expect(res1).toHaveSuccessfulTx({ to: escrow.address });

    val confirm = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body: op,
    });

    val res2 = net.send(alice.address, confirm);
    expect(res2).toHaveFailedTx({exitCode: DEAL_IS_NOT_ACTIVE,});
}

get fun `test not active not confirms`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    checkVsDispute<EscrowConfirm>( EscrowConfirm { deal_id: 0, }, escrow, alice );
}

get fun `test claim pass`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val claim = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   ClaimAfterDeadline {
            deal_id: 0,
        },
    });

    val before = testing.getAccountBalance(alice.address);

    testing.setNow(blockchain.now() + 3601);

    val res1 = net.send(alice.address, claim);
    expect(res1).toHaveSuccessfulTx({ to: escrow.address });

    val after = testing.getAccountBalance(alice.address);
    expect(after).toBeGreater(before + grams("1") - grams("0.1"));
}

get fun `test wrong claim requestors`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    invalidAddressee<ClaimAfterDeadline>( ClaimAfterDeadline { deal_id: 0, }, escrow, [ bob, treasury ], NOT_SENDER_IN_CLAIM )
}

get fun `test not active not claims`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    checkVsDispute<ClaimAfterDeadline>( ClaimAfterDeadline { deal_id: 0, }, escrow, alice );
}

get fun `test claim declined while deal is alive`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    invalidDeadlines<ClaimAfterDeadline>( ClaimAfterDeadline { deal_id: 0, }, escrow, alice, [ blockchain.now(), blockchain.now() + 30 ], DEAL_WAITS_CONFIRM );
}

fun helpRequestRefund(escrow: Escrow, alice: Treasury, bob: Treasury ) {
    val requestRefund = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   RefundRequest {
            deal_id: 0,
        },
    });

    val res1 = net.send(alice.address, requestRefund);
    expect(res1).toHaveSuccessfulTx({ to: escrow.address });

    val response = res1.findTransaction({
        from: escrow.address,
        to: bob.address,
    });
    expect(response).toBeNotNull();
}

fun testRefundPassBySpin(escrow: Escrow, spin: array<Treasury>, alice: Treasury) {

    helpRequestRefund( escrow, spin.get(0), spin.get(1) );

    val confirmRefund = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   RefundConfirm {
            deal_id: 0,
        },
    });

    val before = testing.getAccountBalance(alice.address);

    val res2 = net.send(spin.get(1).address, confirmRefund);
    expect(res2).toHaveSuccessfulTx({ to: escrow.address });

    val after = testing.getAccountBalance(alice.address);
    expect(after).toBeGreater(before + grams("1") - grams("0.1"));
}

get fun `test refund (spin A) pass`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    testRefundPassBySpin(escrow, [bob, alice], alice );
}

get fun `test refund (spin B) pass`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    testRefundPassBySpin(escrow, [alice, bob], alice );
}

get fun `test wrong refund requestor`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    invalidAddressee<RefundRequest>( RefundRequest { deal_id: 0, }, escrow, [ treasury ], NOT_RECIPIENT_IN_REQUEST )
}

get fun `test not active deal can not requested for refund`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    checkVsDispute<RefundRequest>( RefundRequest { deal_id: 0, }, escrow, alice );
}

get fun `test deadline exceeded on request refund`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    invalidDeadlines<RefundRequest>( RefundRequest { deal_id: 0, }, escrow, alice, [ blockchain.now() + 3601, blockchain.now() + 36000 ], DEAL_FIRED );
}

get fun `test wrong refund confirmator`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    helpRequestRefund(escrow, alice, bob);

    invalidAddressee<RefundConfirm>( RefundConfirm { deal_id: 0, }, escrow, [ treasury, alice ], NOT_SENDER_IN_CONFIRM )
}

get fun `test not requested for refund deal can not confimed`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val confirmRefund = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   RefundConfirm {
            deal_id: 0,
        },
    });

    val res2 = net.send(bob.address, confirmRefund);
    expect(res2).toHaveFailedTx({exitCode: DEAL_IS_NOT_ACTIVE,});

    val res3 = net.send(alice.address, confirmRefund);
    expect(res3).toHaveFailedTx({exitCode: DEAL_IS_NOT_ACTIVE,});

}

fun sendDispute(escrow: Escrow, sender: Treasury): SendResultList {
    val dispute = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Dispute { deal_id: 0 },
    });

    return net.send(sender.address, dispute);
}

fun sendAutoResolve(escrow: Escrow, sender: Treasury): SendResultList {
    val autoResolve = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   DisputeAutoResolve { deal_id: 0 },
    });

    return net.send(sender.address, autoResolve);
}

get fun `test dispute pass`() {
    val (escrow, _, arbiter, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, alice);

    val arbitrate = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Arbitrate { deal_id: 0, decision: DECISION_PAY },
    });

    val before = testing.getAccountBalance(bob.address);

    val res2 = net.send(arbiter.address, arbitrate);
    expect(res2).toHaveSuccessfulTx({ to: escrow.address });

    val notice = res2.findTransaction({
        from: escrow.address,
        to: alice.address,
    });
    expect(notice).toBeNotNull();

    val after = testing.getAccountBalance(bob.address);
    expect(after).toBeGreater(before + grams("1") - grams("0.1"));
}

get fun `test dispute by recipient pass`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val res1 = sendDispute(escrow, bob);
    expect(res1).toHaveSuccessfulTx({ to: escrow.address });
}

get fun `test stranger in dispute`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val dispute = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Dispute { deal_id: 0 },
    });

    val res1 = net.send(treasury.address, dispute);
    expect(res1).toHaveFailedTx({exitCode: STRANGER_IN_DISPUTE,});
}

get fun `test dispute after deadline`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    invalidDeadlines<Dispute>( Dispute { deal_id: 0, }, escrow, alice, [ blockchain.now() + 3601, blockchain.now() + 36000 ], DEAL_FIRED );
}

get fun `test arbitrate by non arbiter`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, alice);

    val arbitrate = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Arbitrate { deal_id: 0, decision: DECISION_PAY },
    });

    val res2 = net.send(treasury.address, arbitrate);
    expect(res2).toHaveFailedTx({ exitCode: NOT_ARBITER });
}

get fun `test arbitrate invalid decision`() {
    val (escrow, _, arbiter, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, alice);

    val arbitrate = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Arbitrate { deal_id: 0, decision: 2 },
    });

    val res2 = net.send(arbiter.address, arbitrate);
    expect(res2).toHaveFailedTx({ exitCode: INVALID_OPERATION });
}

get fun `test arbitrate refund pass`() {
    val (escrow, _, arbiter, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, alice);

    val arbitrate = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   Arbitrate { deal_id: 0, decision: DECISION_REFUND },
    });

    val before = testing.getAccountBalance(alice.address);

    val res2 = net.send(arbiter.address, arbitrate);
    expect(res2).toHaveSuccessfulTx({ to: escrow.address });

    val notice = res2.findTransaction({
        from: escrow.address,
        to: bob.address,
    });
    expect(notice).toBeNotNull();

    val after = testing.getAccountBalance(alice.address);
    expect(after).toBeGreater(before + grams("1") - grams("0.1"));
}

get fun `test not active not refund confirms`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    checkVsDispute<RefundConfirm>( RefundConfirm { deal_id: 0, }, escrow, alice );
}

get fun `test dispute auto resolve by sender pass`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, alice);

    testing.setNow(blockchain.now() + 604_801);

    val before = testing.getAccountBalance(alice.address);

    val res1 = sendAutoResolve(escrow, alice);
    expect(res1).toHaveSuccessfulTx({ to: escrow.address });

    val after = testing.getAccountBalance(alice.address);
    expect(after).toBeGreater(before + grams("1") - grams("0.1"));

    val confirm = createMessage({
        bounce: BounceMode.NoBounce,
        value:  grams("0.05"),
        dest:   escrow.address,
        body:   EscrowConfirm { deal_id: 0 },
    });

    val res2 = net.send(alice.address, confirm);
    expect(res2).toHaveFailedTx({exitCode: INVALID_DEAL_ID,});
}

get fun `test dispute auto resolve by recipient pass`() {
    val (escrow, _, _, _treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, bob);

    testing.setNow(blockchain.now() + 604_801);

    val before = testing.getAccountBalance(alice.address);

    val res1 = sendAutoResolve(escrow, bob);
    expect(res1).toHaveSuccessfulTx({ to: escrow.address });

    val after = testing.getAccountBalance(alice.address);
    expect(after).toBeGreater(before + grams("1") - grams("0.1"));
}

get fun `test stranger auto resolve`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, alice);

    val res1 = sendAutoResolve(escrow, treasury);
    expect(res1).toHaveFailedTx({exitCode: STRANGER_IN_DISPUTE,});
}

get fun `test auto resolve on active deal`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    val res1 = sendAutoResolve(escrow, alice);
    expect(res1).toHaveFailedTx({exitCode: INVALID_OPERATION,});
}

get fun `test auto resolve before dispute timeout`() {
    val (escrow, _, _, treasury, alice, bob) = setupTest();

    deploy( escrow, alice, bob );

    sendDispute(escrow, alice);

    testing.setNow(blockchain.now() + 3600);

    val res1 = sendAutoResolve(escrow, alice);
    expect(res1).toHaveFailedTx({exitCode: DISPUTE_TIMEOUT_LIVE,});
}

