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
