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

(define-data-var escrow-id-nonce uint u0)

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

(define-private (execute-settlement (escrow-id uint))
    (let (
            (escrow-data (unwrap! (map-get? escrows escrow-id) ERR_ESCROW_NOT_FOUND))
            (amount (unwrap! (map-get? escrow-funds escrow-id) ERR_ESCROW_NOT_FOUND))
        )
        (try! (as-contract (stx-transfer? amount tx-sender (get defendant escrow-data))))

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
                (try! (as-contract (stx-transfer? amount tx-sender (get defendant escrow-data))))
                (map-set escrows escrow-id
                    (merge escrow-data { status: "completed" })
                )
            )
            (begin
                (try! (as-contract (stx-transfer? amount tx-sender (get plaintiff escrow-data))))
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

(define-public (bulk-create-escrows (escrow-list (list 10
    {
    plaintiff: principal,
    defendant: principal,
    arbitrator: principal,
    amount: uint,
    settlement-terms: (string-ascii 500),
    duration-blocks: uint,
})))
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
