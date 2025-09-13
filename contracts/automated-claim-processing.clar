;; Automated Claim Processing Smart Contract
;; Handles insurance claims with automated validation and payout mechanisms

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CLAIM-NOT-FOUND (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-CLAIM-ALREADY-PROCESSED (err u103))
(define-constant ERR-INSUFFICIENT-FUNDS (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-DISPUTE-PERIOD-EXPIRED (err u106))
(define-constant ERR-CLAIM-REJECTED (err u107))
(define-constant ERR-INVALID-EVIDENCE (err u108))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-CLAIM-AMOUNT u10000000) ;; 10M microSTX
(define-constant MIN-CLAIM-AMOUNT u100) ;; 100 microSTX
(define-constant DISPUTE-PERIOD u144) ;; ~24 hours in blocks
(define-constant AUTO-APPROVAL-THRESHOLD u100000) ;; 100K microSTX

;; Claim status constants
(define-constant STATUS-PENDING u0)
(define-constant STATUS-APPROVED u1)
(define-constant STATUS-REJECTED u2)
(define-constant STATUS-DISPUTED u3)
(define-constant STATUS-PAID u4)

;; Data variables
(define-data-var next-claim-id uint u1)
(define-data-var total-claims-processed uint u0)
(define-data-var total-payouts uint u0)
(define-data-var contract-balance uint u0)

;; Data maps
(define-map claims
  uint
  {
    claimant: principal,
    amount: uint,
    claim-type: (string-ascii 50),
    evidence-hash: (buff 32),
    submission-time: uint,
    status: uint,
    validator: (optional principal),
    payout-time: (optional uint),
    dispute-reason: (optional (string-ascii 200))
  }
)

(define-map claim-evidence
  uint
  {
    description: (string-ascii 500),
    evidence-urls: (list 5 (string-ascii 200)),
    witness-accounts: (list 3 principal)
  }
)

(define-map validator-stats
  principal
  {
    total-validations: uint,
    successful-validations: uint,
    reputation-score: uint
  }
)

(define-map dispute-records
  uint
  {
    disputer: principal,
    dispute-time: uint,
    resolution: (optional bool),
    arbitrator: (optional principal)
  }
)

;; Authorization functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-claim-owner (claim-id uint))
  (match (map-get? claims claim-id)
    claim (is-eq tx-sender (get claimant claim))
    false
  )
)

;; Utility functions
(define-private (is-valid-claim-amount (amount uint))
  (and (>= amount MIN-CLAIM-AMOUNT)
       (<= amount MAX-CLAIM-AMOUNT))
)

(define-private (calculate-validation-fee (amount uint))
  (/ (* amount u10) u1000) ;; 1% validation fee
)

(define-private (is-auto-approvable (amount uint))
  (<= amount AUTO-APPROVAL-THRESHOLD)
)

(define-private (get-current-block-height)
  block-height
)

;; Core claim submission function
(define-public (submit-claim (amount uint) 
                            (claim-type (string-ascii 50))
                            (evidence-hash (buff 32))
                            (description (string-ascii 500))
                            (evidence-urls (list 5 (string-ascii 200))))
  (let (
    (claim-id (var-get next-claim-id))
    (current-height (get-current-block-height))
  )
    (asserts! (is-valid-claim-amount amount) ERR-INVALID-AMOUNT)
    (asserts! (> (len evidence-hash) u0) ERR-INVALID-EVIDENCE)
    
    ;; Create claim record
    (map-set claims claim-id {
      claimant: tx-sender,
      amount: amount,
      claim-type: claim-type,
      evidence-hash: evidence-hash,
      submission-time: current-height,
      status: STATUS-PENDING,
      validator: none,
      payout-time: none,
      dispute-reason: none
    })
    
    ;; Store evidence details
    (map-set claim-evidence claim-id {
      description: description,
      evidence-urls: evidence-urls,
      witness-accounts: (list)
    })
    
    ;; Update counters
    (var-set next-claim-id (+ claim-id u1))
    
    ;; Auto-approve small claims
    (if (is-auto-approvable amount)
      (try! (auto-approve-claim claim-id))
      true
    )
    
    (ok claim-id)
  )
)

;; Automated claim validation
(define-private (auto-approve-claim (claim-id uint))
  (let (
    (claim (unwrap! (map-get? claims claim-id) ERR-CLAIM-NOT-FOUND))
    (current-height (get-current-block-height))
  )
    (map-set claims claim-id (merge claim {
      status: STATUS-APPROVED,
      validator: (some CONTRACT-OWNER)
    }))
    (ok true)
  )
)

;; Manual claim validation by authorized validators
(define-public (validate-claim (claim-id uint) (approve bool) (reason (optional (string-ascii 200))))
  (let (
    (claim (unwrap! (map-get? claims claim-id) ERR-CLAIM-NOT-FOUND))
    (current-height (get-current-block-height))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status claim) STATUS-PENDING) ERR-CLAIM-ALREADY-PROCESSED)
    
    ;; Update claim status
    (map-set claims claim-id (merge claim {
      status: (if approve STATUS-APPROVED STATUS-REJECTED),
      validator: (some tx-sender),
      dispute-reason: reason
    }))
    
    ;; Update validator stats
    (update-validator-stats tx-sender approve)
    
    ;; Process payout if approved
    (if approve
      (begin
        (try! (process-claim-payout claim-id))
        (ok approve)
      )
      (ok approve)
    )
  )
)

;; Process approved claim payout
(define-public (process-payout (claim-id uint))
  (let (
    (claim (unwrap! (map-get? claims claim-id) ERR-CLAIM-NOT-FOUND))
    (current-height (get-current-block-height))
  )
    (asserts! (is-eq (get status claim) STATUS-APPROVED) ERR-INVALID-STATUS)
    (asserts! (>= (var-get contract-balance) (get amount claim)) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer payout to claimant
    (try! (stx-transfer? (get amount claim) (as-contract tx-sender) (get claimant claim)))
    
    ;; Update claim record
    (map-set claims claim-id (merge claim {
      status: STATUS-PAID,
      payout-time: (some current-height)
    }))
    
    ;; Update contract statistics
    (var-set total-payouts (+ (var-get total-payouts) (get amount claim)))
    (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
    (var-set contract-balance (- (var-get contract-balance) (get amount claim)))
    
    (ok (get amount claim))
  )
)

;; Private function to process payouts (called internally)
(define-private (process-claim-payout (claim-id uint))
  (let (
    (claim (unwrap! (map-get? claims claim-id) ERR-CLAIM-NOT-FOUND))
  )
    (if (>= (var-get contract-balance) (get amount claim))
      (process-payout claim-id)
      (ok u0) ;; Insufficient funds, payout pending
    )
  )
)

;; Dispute claim functionality
(define-public (dispute-claim (claim-id uint) (dispute-reason (string-ascii 200)))
  (let (
    (claim (unwrap! (map-get? claims claim-id) ERR-CLAIM-NOT-FOUND))
    (current-height (get-current-block-height))
    (dispute-deadline (+ (get submission-time claim) DISPUTE-PERIOD))
  )
    (asserts! (is-claim-owner claim-id) ERR-NOT-AUTHORIZED)
    (asserts! (<= current-height dispute-deadline) ERR-DISPUTE-PERIOD-EXPIRED)
    (asserts! (is-eq (get status claim) STATUS-REJECTED) ERR-INVALID-STATUS)
    
    ;; Update claim to disputed status
    (map-set claims claim-id (merge claim {
      status: STATUS-DISPUTED
    }))
    
    ;; Record dispute
    (map-set dispute-records claim-id {
      disputer: tx-sender,
      dispute-time: current-height,
      resolution: none,
      arbitrator: none
    })
    
    (ok true)
  )
)

;; Resolve dispute (admin function)
(define-public (resolve-dispute (claim-id uint) (approve bool))
  (let (
    (claim (unwrap! (map-get? claims claim-id) ERR-CLAIM-NOT-FOUND))
    (dispute (unwrap! (map-get? dispute-records claim-id) ERR-CLAIM-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status claim) STATUS-DISPUTED) ERR-INVALID-STATUS)
    
    ;; Update dispute record
    (map-set dispute-records claim-id (merge dispute {
      resolution: (some approve),
      arbitrator: (some tx-sender)
    }))
    
    ;; Update claim status based on resolution
    (map-set claims claim-id (merge claim {
      status: (if approve STATUS-APPROVED STATUS-REJECTED)
    }))
    
    ;; Process payout if approved
    (if approve
      (begin
        (try! (process-claim-payout claim-id))
        (ok approve)
      )
      (ok approve)
    )
  )
)

;; Update validator statistics
(define-private (update-validator-stats (validator principal) (success bool))
  (let (
    (current-stats (default-to {
      total-validations: u0,
      successful-validations: u0,
      reputation-score: u100
    } (map-get? validator-stats validator)))
  )
    (map-set validator-stats validator {
      total-validations: (+ (get total-validations current-stats) u1),
      successful-validations: (if success 
        (+ (get successful-validations current-stats) u1)
        (get successful-validations current-stats)
      ),
      reputation-score: (calculate-reputation-score 
        (+ (get total-validations current-stats) u1)
        (if success 
          (+ (get successful-validations current-stats) u1)
          (get successful-validations current-stats)
        )
      )
    })
  )
)

;; Calculate reputation score based on validation history
(define-private (calculate-reputation-score (total uint) (successful uint))
  (if (> total u0)
    (/ (* successful u100) total)
    u100
  )
)

;; Add funds to contract (for payouts)
(define-public (add-funds (amount uint))
  (begin
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set contract-balance (+ (var-get contract-balance) amount))
    (ok amount)
  )
)

;; Read-only functions
(define-read-only (get-claim-details (claim-id uint))
  (map-get? claims claim-id)
)

(define-read-only (get-claim-evidence (claim-id uint))
  (map-get? claim-evidence claim-id)
)

(define-read-only (get-validator-stats (validator principal))
  (map-get? validator-stats validator)
)

(define-read-only (get-dispute-record (claim-id uint))
  (map-get? dispute-records claim-id)
)

(define-read-only (get-contract-stats)
  {
    total-claims: (- (var-get next-claim-id) u1),
    total-processed: (var-get total-claims-processed),
    total-payouts: (var-get total-payouts),
    contract-balance: (var-get contract-balance)
  }
)

(define-read-only (get-next-claim-id)
  (var-get next-claim-id)
)


;; title: automated-claim-processing
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

