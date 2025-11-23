(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_ESCROW_NOT_FOUND (err u101))
(define-constant ERR_ESCROW_ALREADY_EXISTS (err u102))
(define-constant ERR_INSUFFICIENT_FUNDS (err u103))
(define-constant ERR_ESCROW_NOT_PENDING (err u104))
(define-constant ERR_ESCROW_EXPIRED (err u105))
(define-constant ERR_INVALID_PARTY (err u106))
(define-constant ERR_UNAUTHORIZED_RELEASE (err u107))
(define-constant ERR_ESCROW_ALREADY_COMPLETED (err u108))
(define-constant ERR_INVALID_AMOUNT (err u109))
(define-constant ERR_DISPUTE_ALREADY_RAISED (err u110))
(define-constant ERR_MILESTONE_NOT_FOUND (err u111))
(define-constant ERR_MILESTONE_ALREADY_COMPLETED (err u112))
(define-constant ERR_ALL_MILESTONES_COMPLETED (err u113))
(define-constant ERR_INVALID_MILESTONE_INDEX (err u114))
(define-constant ERR_INSUFFICIENT_FEE_BALANCE (err u115))
(define-constant ERR_INVALID_FEE_RATE (err u116))

(define-data-var escrow-id-nonce uint u0)

(define-constant PLATFORM_FEE_RATE u200)
(define-constant ARBITRATOR_FEE_RATE u300)
(define-constant FEE_DENOMINATOR u10000)

(define-data-var platform-fee-balance uint u0)
(define-data-var total-platform-fees-collected uint u0)

(define-map escrows
    uint
    {
        plaintiff: principal,
        defendant: principal,
        arbitrator: principal,
        amount: uint,
        status: (string-ascii 20),
        created-at: uint,
        expires-at: uint,
        settlement-terms: (string-ascii 500),
        dispute-raised: bool,
        plaintiff-agrees: bool,
        defendant-agrees: bool,
        arbitrator-decision: (optional bool),
        cancel-by-plaintiff: bool,
        cancel-by-defendant: bool,
    }
)

(define-map escrow-funds
    uint
    uint
)

(define-map authorized-arbitrators
    principal
    bool
)

(define-map escrow-milestones
    {
        escrow-id: uint,
        milestone-index: uint,
    }
    {
        description: (string-ascii 200),
        amount: uint,
        completed: bool,
        completed-at: (optional uint),
        approved-by-plaintiff: bool,
        approved-by-defendant: bool,
    }
)

(define-map escrow-milestone-count
    uint
    uint
)

(define-map arbitrator-earnings
    principal
    uint
)

(define-public (initialize-arbitrator (arbitrator principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (ok (map-set authorized-arbitrators arbitrator true))
    )
)

(define-public (create-escrow
        (plaintiff principal)
        (defendant principal)
        (arbitrator principal)
        (amount uint)
        (settlement-terms (string-ascii 500))
        (duration-blocks uint)
    )
    (let (
            (escrow-id (+ (var-get escrow-id-nonce) u1))
            (current-block burn-block-height)
            (expiry-block (+ current-block duration-blocks))
        )
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (is-some (map-get? authorized-arbitrators arbitrator))
            ERR_NOT_AUTHORIZED
        )
        (asserts! (>= (stx-get-balance tx-sender) amount) ERR_INSUFFICIENT_FUNDS)

        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))

        (map-set escrows escrow-id {
            plaintiff: plaintiff,
            defendant: defendant,
            arbitrator: arbitrator,
            amount: amount,
            status: "pending",
            created-at: current-block,
            expires-at: expiry-block,
            settlement-terms: settlement-terms,
            dispute-raised: false,
            plaintiff-agrees: false,
            defendant-agrees: false,
            arbitrator-decision: none,
            cancel-by-plaintiff: false,
            cancel-by-defendant: false,
        })

        (map-set escrow-funds escrow-id amount)
        (var-set escrow-id-nonce escrow-id)
        (ok escrow-id)
    )
)

(define-public (plaintiff-agree-settlement (escrow-id uint))
    (let ((escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
        (asserts! (is-eq tx-sender (get plaintiff escrow-data)) ERR_INVALID_PARTY)
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (< burn-block-height (get expires-at escrow-data))
            ERR_ESCROW_EXPIRED
        )

        (map-set escrows escrow-id (merge escrow-data { plaintiff-agrees: true }))

        (if (get defendant-agrees escrow-data)
            (execute-settlement escrow-id)
            (ok true)
        )
    )
)

(define-public (defendant-agree-settlement (escrow-id uint))
    (let ((escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
        (asserts! (is-eq tx-sender (get defendant escrow-data)) ERR_INVALID_PARTY)
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (< burn-block-height (get expires-at escrow-data))
            ERR_ESCROW_EXPIRED
        )

        (map-set escrows escrow-id (merge escrow-data { defendant-agrees: true }))

        (if (get plaintiff-agrees escrow-data)
            (execute-settlement escrow-id)
            (ok true)
        )
    )
)

(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE_RATE) FEE_DENOMINATOR)
)

(define-private (calculate-arbitrator-fee (amount uint))
    (/ (* amount ARBITRATOR_FEE_RATE) FEE_DENOMINATOR)
)

(define-private (distribute-fees
        (amount uint)
        (arbitrator principal)
    )
    (let (
            (platform-fee (calculate-platform-fee amount))
            (arbitrator-fee (calculate-arbitrator-fee amount))
            (current-arbitrator-earnings (default-to u0 (map-get? arbitrator-earnings arbitrator)))
        )
        (begin
            (var-set platform-fee-balance
                (+ (var-get platform-fee-balance) platform-fee)
            )
            (var-set total-platform-fees-collected
                (+ (var-get total-platform-fees-collected) platform-fee)
            )
            (map-set arbitrator-earnings arbitrator
                (+ current-arbitrator-earnings arbitrator-fee)
            )
            (- amount (+ platform-fee arbitrator-fee))
        )
    )
)

(define-private (execute-settlement (escrow-id uint))
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (amount (unwrap! (map-get? escrow-funds escrow-id) ERR_ESCROW_NOT_FOUND))
            (net-amount (distribute-fees amount (get arbitrator escrow-data)))
        )
        (try! (as-contract (stx-transfer? net-amount tx-sender (get defendant escrow-data))))

        (map-set escrows escrow-id (merge escrow-data { status: "completed" }))
        (map-delete escrow-funds escrow-id)
        (ok true)
    )
)

(define-public (raise-dispute (escrow-id uint))
    (let ((escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
        (asserts!
            (or
                (is-eq tx-sender (get plaintiff escrow-data))
                (is-eq tx-sender (get defendant escrow-data))
            )
            ERR_INVALID_PARTY
        )
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (< burn-block-height (get expires-at escrow-data))
            ERR_ESCROW_EXPIRED
        )
        (asserts! (is-eq (get dispute-raised escrow-data) false)
            ERR_DISPUTE_ALREADY_RAISED
        )

        (map-set escrows escrow-id
            (merge escrow-data {
                dispute-raised: true,
                status: "disputed",
            })
        )
        (ok true)
    )
)

(define-public (arbitrator-decide
        (escrow-id uint)
        (decision bool)
    )
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (amount (unwrap! (map-get? escrow-funds escrow-id) ERR_ESCROW_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender (get arbitrator escrow-data))
            ERR_NOT_AUTHORIZED
        )
        (asserts! (is-eq (get status escrow-data) "disputed")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (is-eq (get dispute-raised escrow-data) true)
            ERR_ESCROW_NOT_PENDING
        )

        (map-set escrows escrow-id
            (merge escrow-data {
                arbitrator-decision: (some decision),
                status: "arbitrated",
            })
        )

        (if decision
            (begin
                (let ((net-amount (distribute-fees amount (get arbitrator escrow-data))))
                    (try! (as-contract (stx-transfer? net-amount tx-sender
                        (get defendant escrow-data)
                    )))
                )
                (map-set escrows escrow-id
                    (merge escrow-data { status: "completed" })
                )
            )
            (begin
                (let ((net-amount (distribute-fees amount (get arbitrator escrow-data))))
                    (try! (as-contract (stx-transfer? net-amount tx-sender
                        (get plaintiff escrow-data)
                    )))
                )
                (map-set escrows escrow-id
                    (merge escrow-data { status: "refunded" })
                )
            )
        )

        (map-delete escrow-funds escrow-id)
        (ok decision)
    )
)

(define-public (refund-expired-escrow (escrow-id uint))
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (amount (unwrap! (map-get? escrow-funds escrow-id) ERR_ESCROW_NOT_FOUND))
        )
        (asserts! (>= burn-block-height (get expires-at escrow-data))
            ERR_ESCROW_EXPIRED
        )
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (is-eq (get dispute-raised escrow-data) false)
            ERR_DISPUTE_ALREADY_RAISED
        )

        (try! (as-contract (stx-transfer? amount tx-sender (get plaintiff escrow-data))))

        (map-set escrows escrow-id
            (merge escrow-data { status: "expired-refunded" })
        )
        (map-delete escrow-funds escrow-id)
        (ok true)
    )
)

(define-public (emergency-release
        (escrow-id uint)
        (recipient principal)
    )
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (amount (unwrap! (map-get? escrow-funds escrow-id) ERR_ESCROW_NOT_FOUND))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (asserts!
            (or
                (is-eq (get status escrow-data) "pending")
                (is-eq (get status escrow-data) "disputed")
            )
            ERR_ESCROW_ALREADY_COMPLETED
        )

        (try! (as-contract (stx-transfer? amount tx-sender recipient)))

        (map-set escrows escrow-id
            (merge escrow-data { status: "emergency-released" })
        )
        (map-delete escrow-funds escrow-id)
        (ok true)
    )
)

(define-public (modify-settlement-terms
        (escrow-id uint)
        (new-terms (string-ascii 500))
    )
    (let ((escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
        (asserts!
            (or
                (is-eq tx-sender (get plaintiff escrow-data))
                (is-eq tx-sender (get defendant escrow-data))
            )
            ERR_INVALID_PARTY
        )
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (< burn-block-height (get expires-at escrow-data))
            ERR_ESCROW_EXPIRED
        )

        (map-set escrows escrow-id
            (merge escrow-data {
                settlement-terms: new-terms,
                plaintiff-agrees: false,
                defendant-agrees: false,
            })
        )
        (ok true)
    )
)

(define-public (extend-escrow
        (escrow-id uint)
        (additional-blocks uint)
    )
    (let ((escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND)))
        (asserts!
            (or
                (is-eq tx-sender (get plaintiff escrow-data))
                (is-eq tx-sender (get defendant escrow-data))
                (is-eq tx-sender (get arbitrator escrow-data))
            )
            ERR_INVALID_PARTY
        )
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )

        (map-set escrows escrow-id
            (merge escrow-data { expires-at: (+ (get expires-at escrow-data) additional-blocks) })
        )
        (ok true)
    )
)

(define-public (withdraw-platform-fees (amount uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (asserts! (<= amount (var-get platform-fee-balance))
            ERR_INSUFFICIENT_FEE_BALANCE
        )
        (try! (as-contract (stx-transfer? amount tx-sender CONTRACT_OWNER)))
        (var-set platform-fee-balance (- (var-get platform-fee-balance) amount))
        (ok amount)
    )
)

(define-public (withdraw-arbitrator-earnings)
    (let ((earnings (default-to u0 (map-get? arbitrator-earnings tx-sender))))
        (asserts! (> earnings u0) ERR_INSUFFICIENT_FEE_BALANCE)
        (try! (as-contract (stx-transfer? earnings tx-sender tx-sender)))
        (map-delete arbitrator-earnings tx-sender)
        (ok earnings)
    )
)

(define-public (pay-arbitration-fee (escrow-id uint))
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (fee (calculate-arbitration-fee (get amount escrow-data)))
        )
        (asserts!
            (or
                (is-eq tx-sender (get plaintiff escrow-data))
                (is-eq tx-sender (get defendant escrow-data))
            )
            ERR_INVALID_PARTY
        )
        (asserts! (is-eq (get status escrow-data) "disputed")
            ERR_ESCROW_NOT_PENDING
        )

        (try! (stx-transfer? fee tx-sender (get arbitrator escrow-data)))
        (ok fee)
    )
)

(define-public (request-cancel-escrow (escrow-id uint))
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (amount (unwrap! (map-get? escrow-funds escrow-id) ERR_ESCROW_NOT_FOUND))
        )
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts!
            (or
                (is-eq tx-sender (get plaintiff escrow-data))
                (is-eq tx-sender (get defendant escrow-data))
            )
            ERR_INVALID_PARTY
        )
        (let ((updated (if (is-eq tx-sender (get plaintiff escrow-data))
                (merge escrow-data { cancel-by-plaintiff: true })
                (merge escrow-data { cancel-by-defendant: true })
            )))
            (begin
                (map-set escrows escrow-id updated)
                (if (and (get cancel-by-plaintiff updated) (get cancel-by-defendant updated))
                    (begin
                        (try! (as-contract (stx-transfer? amount tx-sender
                            (get plaintiff escrow-data)
                        )))
                        (map-set escrows escrow-id
                            (merge updated { status: "mutually-cancelled" })
                        )
                        (map-delete escrow-funds escrow-id)
                        (ok true)
                    )
                    (ok true)
                )
            )
        )
    )
)

(define-public (bulk-create-escrows (escrow-list (list
    10
    {
        plaintiff: principal,
        defendant: principal,
        arbitrator: principal,
        amount: uint,
        settlement-terms: (string-ascii 500),
        duration-blocks: uint,
    }
)))
    (ok (map create-single-escrow escrow-list))
)

(define-private (create-single-escrow (escrow-params {
    plaintiff: principal,
    defendant: principal,
    arbitrator: principal,
    amount: uint,
    settlement-terms: (string-ascii 500),
    duration-blocks: uint,
}))
    (create-escrow (get plaintiff escrow-params) (get defendant escrow-params)
        (get arbitrator escrow-params) (get amount escrow-params)
        (get settlement-terms escrow-params)
        (get duration-blocks escrow-params)
    )
)

(define-public (create-milestone-escrow
        (plaintiff principal)
        (defendant principal)
        (arbitrator principal)
        (settlement-terms (string-ascii 500))
        (duration-blocks uint)
        (milestones (list 10 {
            description: (string-ascii 200),
            amount: uint,
        }))
    )
    (let (
            (escrow-id (+ (var-get escrow-id-nonce) u1))
            (current-block burn-block-height)
            (expiry-block (+ current-block duration-blocks))
            (total-amount (fold + (map get-milestone-amount milestones) u0))
        )
        (asserts! (> total-amount u0) ERR_INVALID_AMOUNT)
        (asserts! (> (len milestones) u0) ERR_INVALID_AMOUNT)
        (asserts! (is-some (map-get? authorized-arbitrators arbitrator))
            ERR_NOT_AUTHORIZED
        )
        (asserts! (>= (stx-get-balance tx-sender) total-amount)
            ERR_INSUFFICIENT_FUNDS
        )

        (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))

        (map-set escrows escrow-id {
            plaintiff: plaintiff,
            defendant: defendant,
            arbitrator: arbitrator,
            amount: total-amount,
            status: "pending",
            created-at: current-block,
            expires-at: expiry-block,
            settlement-terms: settlement-terms,
            dispute-raised: false,
            plaintiff-agrees: false,
            defendant-agrees: false,
            arbitrator-decision: none,
            cancel-by-plaintiff: false,
            cancel-by-defendant: false,
        })

        (map-set escrow-funds escrow-id total-amount)
        (map-set escrow-milestone-count escrow-id (len milestones))
        (var-set escrow-id-nonce escrow-id)

        (fold setup-single-milestone milestones {
            escrow-id: escrow-id,
            index: u0,
        })
        (ok escrow-id)
    )
)

(define-private (get-milestone-amount (milestone {
    description: (string-ascii 200),
    amount: uint,
}))
    (get amount milestone)
)

(define-private (setup-single-milestone
        (milestone {
            description: (string-ascii 200),
            amount: uint,
        })
        (acc {
            escrow-id: uint,
            index: uint,
        })
    )
    (begin
        (map-set escrow-milestones {
            escrow-id: (get escrow-id acc),
            milestone-index: (get index acc),
        } {
            description: (get description milestone),
            amount: (get amount milestone),
            completed: false,
            completed-at: none,
            approved-by-plaintiff: false,
            approved-by-defendant: false,
        })
        {
            escrow-id: (get escrow-id acc),
            index: (+ (get index acc) u1),
        }
    )
)

(define-public (approve-milestone
        (escrow-id uint)
        (milestone-index uint)
    )
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (milestone-key {
                escrow-id: escrow-id,
                milestone-index: milestone-index,
            })
            (milestone-data (unwrap! (map-get? escrow-milestones milestone-key)
                ERR_MILESTONE_NOT_FOUND
            ))
        )
        (asserts!
            (or
                (is-eq tx-sender (get plaintiff escrow-data))
                (is-eq tx-sender (get defendant escrow-data))
            )
            ERR_INVALID_PARTY
        )
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (< burn-block-height (get expires-at escrow-data))
            ERR_ESCROW_EXPIRED
        )
        (asserts! (is-eq (get completed milestone-data) false)
            ERR_MILESTONE_ALREADY_COMPLETED
        )

        (let ((updated-milestone (if (is-eq tx-sender (get plaintiff escrow-data))
                (merge milestone-data { approved-by-plaintiff: true })
                (merge milestone-data { approved-by-defendant: true })
            )))
            (map-set escrow-milestones milestone-key updated-milestone)

            (if (and (get approved-by-plaintiff updated-milestone) (get approved-by-defendant updated-milestone))
                (complete-milestone escrow-id milestone-index)
                (ok true)
            )
        )
    )
)

(define-private (complete-milestone
        (escrow-id uint)
        (milestone-index uint)
    )
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (milestone-key {
                escrow-id: escrow-id,
                milestone-index: milestone-index,
            })
            (milestone-data (unwrap! (map-get? escrow-milestones milestone-key)
                ERR_MILESTONE_NOT_FOUND
            ))
            (milestone-amount (get amount milestone-data))
            (current-balance (unwrap! (map-get? escrow-funds escrow-id) ERR_ESCROW_NOT_FOUND))
            (net-milestone-amount (distribute-fees milestone-amount (get arbitrator escrow-data)))
        )
        (begin
            (try! (as-contract (stx-transfer? net-milestone-amount tx-sender
                (get defendant escrow-data)
            )))

            (map-set escrow-milestones milestone-key
                (merge milestone-data {
                    completed: true,
                    completed-at: (some burn-block-height),
                })
            )

            (map-set escrow-funds escrow-id (- current-balance milestone-amount))

            (if (is-eq (- current-balance milestone-amount) u0)
                (map-set escrows escrow-id
                    (merge escrow-data { status: "completed" })
                )
                true
            )

            (ok true)
        )
    )
)

(define-public (reject-milestone
        (escrow-id uint)
        (milestone-index uint)
    )
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (milestone-key {
                escrow-id: escrow-id,
                milestone-index: milestone-index,
            })
            (milestone-data (unwrap! (map-get? escrow-milestones milestone-key)
                ERR_MILESTONE_NOT_FOUND
            ))
        )
        (asserts!
            (or
                (is-eq tx-sender (get plaintiff escrow-data))
                (is-eq tx-sender (get defendant escrow-data))
            )
            ERR_INVALID_PARTY
        )
        (asserts! (is-eq (get status escrow-data) "pending")
            ERR_ESCROW_NOT_PENDING
        )
        (asserts! (< burn-block-height (get expires-at escrow-data))
            ERR_ESCROW_EXPIRED
        )
        (asserts! (is-eq (get completed milestone-data) false)
            ERR_MILESTONE_ALREADY_COMPLETED
        )

        (map-set escrow-milestones milestone-key
            (merge milestone-data {
                approved-by-plaintiff: false,
                approved-by-defendant: false,
            })
        )
        (ok true)
    )
)

(define-read-only (get-escrow-details (escrow-id uint))
    (map-get? escrows escrow-id)
)

(define-read-only (get-escrow-amount (escrow-id uint))
    (map-get? escrow-funds escrow-id)
)

(define-read-only (get-current-escrow-id)
    (var-get escrow-id-nonce)
)

(define-read-only (is-authorized-arbitrator (arbitrator principal))
    (default-to false (map-get? authorized-arbitrators arbitrator))
)

(define-read-only (get-escrow-status (escrow-id uint))
    (match (map-get? escrows escrow-id)
        escrow-data (some (get status escrow-data))
        none
    )
)

(define-read-only (is-escrow-expired (escrow-id uint))
    (match (map-get? escrows escrow-id)
        escrow-data (>= burn-block-height (get expires-at escrow-data))
        false
    )
)

(define-read-only (get-escrow-parties (escrow-id uint))
    (match (map-get? escrows escrow-id)
        escrow-data (some {
            plaintiff: (get plaintiff escrow-data),
            defendant: (get defendant escrow-data),
            arbitrator: (get arbitrator escrow-data),
        })
        none
    )
)

(define-read-only (get-agreement-status (escrow-id uint))
    (match (map-get? escrows escrow-id)
        escrow-data (some {
            plaintiff-agrees: (get plaintiff-agrees escrow-data),
            defendant-agrees: (get defendant-agrees escrow-data),
            both-agree: (and (get plaintiff-agrees escrow-data) (get defendant-agrees escrow-data)),
        })
        none
    )
)

(define-read-only (get-dispute-info (escrow-id uint))
    (match (map-get? escrows escrow-id)
        escrow-data (some {
            dispute-raised: (get dispute-raised escrow-data),
            arbitrator-decision: (get arbitrator-decision escrow-data),
        })
        none
    )
)

(define-read-only (get-contract-balance)
    (stx-get-balance (as-contract tx-sender))
)

(define-read-only (calculate-arbitration-fee (amount uint))
    (/ (* amount u5) u100)
)

(define-read-only (get-contract-stats)
    (let (
            (total-escrows (var-get escrow-id-nonce))
            (contract-balance (stx-get-balance (as-contract tx-sender)))
        )
        {
            total-escrows: total-escrows,
            contract-balance: contract-balance,
        }
    )
)

(define-read-only (get-milestone-details
        (escrow-id uint)
        (milestone-index uint)
    )
    (map-get? escrow-milestones {
        escrow-id: escrow-id,
        milestone-index: milestone-index,
    })
)

(define-read-only (get-milestone-count (escrow-id uint))
    (default-to u0 (map-get? escrow-milestone-count escrow-id))
)

(define-read-only (is-milestone-completed
        (escrow-id uint)
        (milestone-index uint)
    )
    (match (map-get? escrow-milestones {
        escrow-id: escrow-id,
        milestone-index: milestone-index,
    })
        milestone-data (get completed milestone-data)
        false
    )
)

(define-read-only (get-platform-fee-balance)
    (var-get platform-fee-balance)
)

(define-read-only (get-total-platform-fees-collected)
    (var-get total-platform-fees-collected)
)

(define-read-only (get-arbitrator-earnings (arbitrator principal))
    (default-to u0 (map-get? arbitrator-earnings arbitrator))
)

(define-read-only (get-fee-rates)
    {
        platform-fee-rate: PLATFORM_FEE_RATE,
        arbitrator-fee-rate: ARBITRATOR_FEE_RATE,
        fee-denominator: FEE_DENOMINATOR,
    }
)

(define-read-only (calculate-fees-for-amount (amount uint))
    {
        platform-fee: (calculate-platform-fee amount),
        arbitrator-fee: (calculate-arbitrator-fee amount),
        net-amount: (- amount
            (+ (calculate-platform-fee amount) (calculate-arbitrator-fee amount))
        ),
        total-fees: (+ (calculate-platform-fee amount) (calculate-arbitrator-fee amount)),
    }
)

(define-read-only (get-cancel-status (escrow-id uint))
    (match (map-get? escrows escrow-id)
        escrow-data (some {
            cancel-by-plaintiff: (get cancel-by-plaintiff escrow-data),
            cancel-by-defendant: (get cancel-by-defendant escrow-data),
            both-cancelled: (and (get cancel-by-plaintiff escrow-data) (get cancel-by-defendant escrow-data)),
        })
        none
    )
)

(define-data-var escrow-template-nonce uint u0)

(define-map escrow-templates
    uint
    {
        creator: principal,
        arbitrator: principal,
        default-duration-blocks: uint,
        default-settlement-terms: (string-ascii 500),
        active: bool,
    }
)

(define-public (create-escrow-template
        (arbitrator principal)
        (default-duration-blocks uint)
        (default-terms (string-ascii 500))
    )
    (let ((template-id (+ (var-get escrow-template-nonce) u1)))
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (asserts! (> default-duration-blocks u0) ERR_INVALID_AMOUNT)
        (map-set escrow-templates template-id {
            creator: tx-sender,
            arbitrator: arbitrator,
            default-duration-blocks: default-duration-blocks,
            default-settlement-terms: default-terms,
            active: true,
        })
        (var-set escrow-template-nonce template-id)
        (ok template-id)
    )
)

(define-public (set-escrow-template-active
        (template-id uint)
        (active bool)
    )
    (let ((template (unwrap! (map-get? escrow-templates template-id) ERR_ESCROW_NOT_FOUND)))
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (map-set escrow-templates template-id (merge template { active: active }))
        (ok active)
    )
)

(define-read-only (get-escrow-template (template-id uint))
    (map-get? escrow-templates template-id)
)

(define-public (create-escrow-from-template
        (template-id uint)
        (plaintiff principal)
        (defendant principal)
        (amount uint)
        (duration-override (optional uint))
        (terms-override (optional (string-ascii 500)))
    )
    (let (
            (template (unwrap! (map-get? escrow-templates template-id) ERR_ESCROW_NOT_FOUND))
            (duration (match duration-override
                d
                d (get default-duration-blocks template)
            ))
            (terms (match terms-override
                t
                t (get default-settlement-terms template)
            ))
        )
        (asserts! (is-eq (get active template) true) ERR_ESCROW_NOT_FOUND)
        (create-escrow plaintiff defendant (get arbitrator template) amount terms
            duration
        )
    )
)
