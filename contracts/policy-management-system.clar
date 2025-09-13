;; Policy Management System Smart Contract
;; Comprehensive insurance policy creation, management, and lifecycle handling

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-POLICY-NOT-FOUND (err u201))
(define-constant ERR-INVALID-PREMIUM (err u202))
(define-constant ERR-POLICY-EXPIRED (err u203))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u204))
(define-constant ERR-POLICY-INACTIVE (err u205))
(define-constant ERR-INVALID-COVERAGE (err u206))
(define-constant ERR-PREMIUM-OVERDUE (err u207))
(define-constant ERR-INVALID-TERM (err u208))
(define-constant ERR-RISK-TOO-HIGH (err u209))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-COVERAGE-AMOUNT u100000000) ;; 100M microSTX
(define-constant MIN-COVERAGE-AMOUNT u1000) ;; 1K microSTX
(define-constant MIN-POLICY-TERM u30) ;; 30 blocks minimum
(define-constant MAX-POLICY-TERM u525600) ;; ~1 year in blocks
(define-constant GRACE-PERIOD u144) ;; ~24 hours in blocks
(define-constant BASE-PREMIUM-RATE u100) ;; Base rate per 1000 STX coverage

;; Policy status constants
(define-constant STATUS-ACTIVE u0)
(define-constant STATUS-INACTIVE u1)
(define-constant STATUS-EXPIRED u2)
(define-constant STATUS-CANCELLED u3)
(define-constant STATUS-SUSPENDED u4)

;; Policy type constants
(define-constant TYPE-AUTO u0)
(define-constant TYPE-PROPERTY u1)
(define-constant TYPE-HEALTH u2)
(define-constant TYPE-LIFE u3)
(define-constant TYPE-BUSINESS u4)

;; Risk level constants
(define-constant RISK-LOW u0)
(define-constant RISK-MEDIUM u1)
(define-constant RISK-HIGH u2)
(define-constant RISK-VERY-HIGH u3)

;; Data variables
(define-data-var next-policy-id uint u1)
(define-data-var total-policies-created uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var active-policies-count uint u0)

;; Data maps
(define-map policies
  uint
  {
    policy-holder: principal,
    policy-type: uint,
    coverage-amount: uint,
    premium-amount: uint,
    term-length: uint,
    creation-time: uint,
    expiry-time: uint,
    status: uint,
    risk-level: uint,
    last-premium-payment: uint,
    next-premium-due: uint,
    total-premiums-paid: uint,
    claims-made: uint
  }
)

(define-map policy-details
  uint
  {
    description: (string-ascii 500),
    terms-conditions: (string-ascii 1000),
    deductible-amount: uint,
    beneficiaries: (list 5 principal),
    covered-events: (list 10 (string-ascii 100))
  }
)

(define-map premium-history
  { policy-id: uint, payment-id: uint }
  {
    payer: principal,
    amount: uint,
    payment-time: uint,
    period-covered: uint
  }
)

(define-map policy-modifications
  uint
  {
    modification-count: uint,
    last-modified: uint,
    modifier: principal
  }
)

(define-map risk-assessments
  principal
  {
    total-policies: uint,
    claims-ratio: uint,
    risk-score: uint,
    last-assessment: uint
  }
)

(define-map coverage-validations
  { policy-id: uint, event-hash: (buff 32) }
  {
    is-covered: bool,
    validation-time: uint,
    validator: principal
  }
)

;; Authorization functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-policy-holder (policy-id uint))
  (match (map-get? policies policy-id)
    policy (is-eq tx-sender (get policy-holder policy))
    false
  )
)

;; Utility functions
(define-private (is-valid-coverage-amount (amount uint))
  (and (>= amount MIN-COVERAGE-AMOUNT)
       (<= amount MAX-COVERAGE-AMOUNT))
)

(define-private (is-valid-policy-term (term uint))
  (and (>= term MIN-POLICY-TERM)
       (<= term MAX-POLICY-TERM))
)

(define-private (get-current-block-height)
  block-height
)

(define-private (calculate-premium (coverage-amount uint) (risk-level uint) (term uint))
  (let (
    (base-premium (/ (* coverage-amount BASE-PREMIUM-RATE) u100000))
    (risk-multiplier (+ u100 (* risk-level u50))) ;; 100%, 150%, 200%, 250%
    (term-discount (if (> term u4320) u90 u100)) ;; 10% discount for yearly terms
  )
    (/ (* base-premium risk-multiplier term-discount) u10000)
  )
)

(define-private (calculate-expiry-time (creation-time uint) (term-length uint))
  (+ creation-time term-length)
)

(define-private (is-policy-active (policy-id uint))
  (match (map-get? policies policy-id)
    policy (and (is-eq (get status policy) STATUS-ACTIVE)
               (> (get expiry-time policy) (get-current-block-height)))
    false
  )
)

;; Risk assessment functions
(define-private (assess-risk-level (policy-holder principal) (policy-type uint) (coverage-amount uint))
  (let (
    (holder-assessment (default-to {
      total-policies: u0,
      claims-ratio: u0,
      risk-score: u0,
      last-assessment: u0
    } (map-get? risk-assessments policy-holder)))
    (claims-factor (get claims-ratio holder-assessment))
    (coverage-factor (if (> coverage-amount u1000000) u1 u0))
    (history-factor (if (> (get total-policies holder-assessment) u5) u1 u0))
  )
    (let ((total-risk-factors (+ claims-factor coverage-factor history-factor)))
      (if (<= total-risk-factors u1)
        RISK-LOW
        (if (<= total-risk-factors u2)
          RISK-MEDIUM
          (if (<= total-risk-factors u3)
            RISK-HIGH
            RISK-VERY-HIGH
          )
        )
      )
    )
  )
)

;; Core policy creation function
(define-public (create-policy (policy-type uint)
                             (coverage-amount uint)
                             (term-length uint)
                             (description (string-ascii 500))
                             (deductible-amount uint)
                             (beneficiaries (list 5 principal)))
  (let (
    (policy-id (var-get next-policy-id))
    (current-height (get-current-block-height))
    (risk-level (assess-risk-level tx-sender policy-type coverage-amount))
    (premium-amount (calculate-premium coverage-amount risk-level term-length))
    (expiry-time (calculate-expiry-time current-height term-length))
  )
    (asserts! (is-valid-coverage-amount coverage-amount) ERR-INVALID-COVERAGE)
    (asserts! (is-valid-policy-term term-length) ERR-INVALID-TERM)
    (asserts! (<= policy-type TYPE-BUSINESS) ERR-INVALID-COVERAGE)
    (asserts! (<= risk-level RISK-HIGH) ERR-RISK-TOO-HIGH) ;; Reject very high risk
    
    ;; Create policy record
    (map-set policies policy-id {
      policy-holder: tx-sender,
      policy-type: policy-type,
      coverage-amount: coverage-amount,
      premium-amount: premium-amount,
      term-length: term-length,
      creation-time: current-height,
      expiry-time: expiry-time,
      status: STATUS-ACTIVE,
      risk-level: risk-level,
      last-premium-payment: current-height,
      next-premium-due: (+ current-height u2160), ;; ~15 days
      total-premiums-paid: u0,
      claims-made: u0
    })
    
    ;; Store policy details
    (map-set policy-details policy-id {
      description: description,
      terms-conditions: "Standard terms and conditions apply. Coverage subject to policy limits and deductibles.",
      deductible-amount: deductible-amount,
      beneficiaries: beneficiaries,
      covered-events: (list "accident" "theft" "damage" "liability")
    })
    
    ;; Initialize modification tracking
    (map-set policy-modifications policy-id {
      modification-count: u0,
      last-modified: current-height,
      modifier: tx-sender
    })
    
    ;; Update counters
    (var-set next-policy-id (+ policy-id u1))
    (var-set total-policies-created (+ (var-get total-policies-created) u1))
    (var-set active-policies-count (+ (var-get active-policies-count) u1))
    
    ;; Update risk assessment
    (update-risk-assessment tx-sender)
    
    (ok policy-id)
  )
)

;; Premium payment function
(define-public (pay-premium (policy-id uint) (amount uint))
  (let (
    (policy (unwrap! (map-get? policies policy-id) ERR-POLICY-NOT-FOUND))
    (current-height (get-current-block-height))
    (expected-premium (get premium-amount policy))
  )
    (asserts! (is-policy-holder policy-id) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status policy) STATUS-ACTIVE) ERR-POLICY-INACTIVE)
    (asserts! (>= amount expected-premium) ERR-INSUFFICIENT-PAYMENT)
    
    ;; Process payment
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update policy record
    (map-set policies policy-id (merge policy {
      last-premium-payment: current-height,
      next-premium-due: (+ current-height u2160),
      total-premiums-paid: (+ (get total-premiums-paid policy) amount)
    }))
    
    ;; Record payment in history
    (record-premium-payment policy-id amount current-height)
    
    ;; Update contract statistics
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) amount))
    
    (ok amount)
  )
)

;; Record premium payment in history
(define-private (record-premium-payment (policy-id uint) (amount uint) (payment-time uint))
  (let (
    (payment-id (+ (get-total-payments-for-policy policy-id) u1))
  )
    (map-set premium-history { policy-id: policy-id, payment-id: payment-id } {
      payer: tx-sender,
      amount: amount,
      payment-time: payment-time,
      period-covered: u2160 ;; 15 days coverage
    })
  )
)

;; Get total payments count for a policy
(define-private (get-total-payments-for-policy (policy-id uint))
  (let (
    (policy (unwrap-panic (map-get? policies policy-id)))
  )
    (/ (get total-premiums-paid policy) (get premium-amount policy))
  )
)

;; Policy update function
(define-public (update-policy (policy-id uint) 
                             (new-coverage-amount (optional uint))
                             (new-beneficiaries (optional (list 5 principal))))
  (let (
    (policy (unwrap! (map-get? policies policy-id) ERR-POLICY-NOT-FOUND))
    (details (unwrap! (map-get? policy-details policy-id) ERR-POLICY-NOT-FOUND))
    (modifications (unwrap! (map-get? policy-modifications policy-id) ERR-POLICY-NOT-FOUND))
    (current-height (get-current-block-height))
  )
    (asserts! (is-policy-holder policy-id) ERR-NOT-AUTHORIZED)
    (asserts! (is-policy-active policy-id) ERR-POLICY-INACTIVE)
    
    ;; Update coverage amount if provided
    (match new-coverage-amount
      coverage-amount 
        (begin
          (asserts! (is-valid-coverage-amount coverage-amount) ERR-INVALID-COVERAGE)
          (let (
            (new-premium (calculate-premium coverage-amount (get risk-level policy) (get term-length policy)))
          )
            (map-set policies policy-id (merge policy {
              coverage-amount: coverage-amount,
              premium-amount: new-premium
            }))
          )
        )
      true ;; No coverage change
    )
    
    ;; Update beneficiaries if provided
    (match new-beneficiaries
      beneficiaries
        (map-set policy-details policy-id (merge details {
          beneficiaries: beneficiaries
        }))
      true ;; No beneficiaries change
    )
    
    ;; Update modification tracking
    (map-set policy-modifications policy-id {
      modification-count: (+ (get modification-count modifications) u1),
      last-modified: current-height,
      modifier: tx-sender
    })
    
    (ok true)
  )
)

;; Coverage validation function
(define-public (validate-coverage (policy-id uint) (event-hash (buff 32)) (event-type (string-ascii 100)))
  (let (
    (policy (unwrap! (map-get? policies policy-id) ERR-POLICY-NOT-FOUND))
    (details (unwrap! (map-get? policy-details policy-id) ERR-POLICY-NOT-FOUND))
    (current-height (get-current-block-height))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED) ;; Only authorized validators
    (asserts! (is-policy-active policy-id) ERR-POLICY-INACTIVE)
    
    (let (
      (is-covered (is-event-covered event-type (get covered-events details)))
    )
      ;; Record validation
      (map-set coverage-validations { policy-id: policy-id, event-hash: event-hash } {
        is-covered: is-covered,
        validation-time: current-height,
        validator: tx-sender
      })
      
      (ok is-covered)
    )
  )
)

;; Check if event type is covered
(define-private (is-event-covered (event-type (string-ascii 100)) (covered-events (list 10 (string-ascii 100))))
  (is-some (index-of? covered-events event-type))
)

;; Policy renewal function
(define-public (renew-policy (policy-id uint) (new-term-length uint))
  (let (
    (policy (unwrap! (map-get? policies policy-id) ERR-POLICY-NOT-FOUND))
    (current-height (get-current-block-height))
    (grace-deadline (+ (get expiry-time policy) GRACE-PERIOD))
  )
    (asserts! (is-policy-holder policy-id) ERR-NOT-AUTHORIZED)
    (asserts! (<= current-height grace-deadline) ERR-POLICY-EXPIRED)
    (asserts! (is-valid-policy-term new-term-length) ERR-INVALID-TERM)
    
    (let (
      (new-expiry (+ current-height new-term-length))
      (new-premium (calculate-premium (get coverage-amount policy) (get risk-level policy) new-term-length))
    )
      ;; Update policy with new term
      (map-set policies policy-id (merge policy {
        term-length: new-term-length,
        expiry-time: new-expiry,
        premium-amount: new-premium,
        status: STATUS-ACTIVE,
        next-premium-due: (+ current-height u2160)
      }))
      
      (ok new-expiry)
    )
  )
)

;; Cancel policy function
(define-public (cancel-policy (policy-id uint) (reason (string-ascii 200)))
  (let (
    (policy (unwrap! (map-get? policies policy-id) ERR-POLICY-NOT-FOUND))
    (current-height (get-current-block-height))
  )
    (asserts! (or (is-policy-holder policy-id) (is-contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status policy) STATUS-CANCELLED)) ERR-POLICY-INACTIVE)
    
    ;; Update policy status
    (map-set policies policy-id (merge policy {
      status: STATUS-CANCELLED
    }))
    
    ;; Update active policies count
    (var-set active-policies-count (- (var-get active-policies-count) u1))
    
    (ok true)
  )
)

;; Premium calculation for external use
(define-public (calculate-premium-quote (coverage-amount uint) (policy-type uint) (term-length uint))
  (let (
    (risk-level (assess-risk-level tx-sender policy-type coverage-amount))
  )
    (asserts! (is-valid-coverage-amount coverage-amount) ERR-INVALID-COVERAGE)
    (asserts! (is-valid-policy-term term-length) ERR-INVALID-TERM)
    
    (ok (calculate-premium coverage-amount risk-level term-length))
  )
)

;; Update risk assessment for policy holder
(define-private (update-risk-assessment (policy-holder principal))
  (let (
    (current-assessment (default-to {
      total-policies: u0,
      claims-ratio: u0,
      risk-score: u0,
      last-assessment: u0
    } (map-get? risk-assessments policy-holder)))
    (current-height (get-current-block-height))
  )
    (map-set risk-assessments policy-holder {
      total-policies: (+ (get total-policies current-assessment) u1),
      claims-ratio: (get claims-ratio current-assessment), ;; Will be updated by claims contract
      risk-score: (get risk-score current-assessment),
      last-assessment: current-height
    })
  )
)

;; Read-only functions
(define-read-only (get-policy-details (policy-id uint))
  (map-get? policies policy-id)
)

(define-read-only (get-policy-extended-details (policy-id uint))
  (map-get? policy-details policy-id)
)

(define-read-only (get-premium-history (policy-id uint) (payment-id uint))
  (map-get? premium-history { policy-id: policy-id, payment-id: payment-id })
)

(define-read-only (get-policy-modifications (policy-id uint))
  (map-get? policy-modifications policy-id)
)

(define-read-only (get-risk-assessment (policy-holder principal))
  (map-get? risk-assessments policy-holder)
)

(define-read-only (get-coverage-validation (policy-id uint) (event-hash (buff 32)))
  (map-get? coverage-validations { policy-id: policy-id, event-hash: event-hash })
)

(define-read-only (get-contract-stats)
  {
    total-policies: (- (var-get next-policy-id) u1),
    active-policies: (var-get active-policies-count),
    total-premiums: (var-get total-premiums-collected),
    policies-created: (var-get total-policies-created)
  }
)

(define-read-only (is-policy-current (policy-id uint))
  (match (map-get? policies policy-id)
    policy {
      is-active: (is-eq (get status policy) STATUS-ACTIVE),
      is-expired: (<= (get expiry-time policy) (get-current-block-height)),
      premium-due: (<= (get next-premium-due policy) (get-current-block-height))
    }
    {
      is-active: false,
      is-expired: true,
      premium-due: true
    }
  )
)


;; title: policy-management-system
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

