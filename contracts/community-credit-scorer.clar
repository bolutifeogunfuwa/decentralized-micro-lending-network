;; Community Credit Scorer Contract
;; Assess borrower creditworthiness using social networks, track repayment history,
;; evaluate local economic conditions, manage peer endorsements, and calculate risk scores

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INVALID-BORROWER (err u101))
(define-constant ERR-INVALID-ENDORSER (err u102))
(define-constant ERR-ALREADY-ENDORSED (err u103))
(define-constant ERR-INSUFFICIENT-ENDORSEMENTS (err u104))
(define-constant ERR-INVALID-SCORE (err u105))
(define-constant ERR-BORROWER-NOT-FOUND (err u106))
(define-constant ERR-INVALID-AMOUNT (err u107))

;; Data structures
(define-map borrower-profiles
  { borrower: principal }
  {
    base-score: uint,
    endorsement-count: uint,
    total-loans: uint,
    successful-repayments: uint,
    defaults: uint,
    community-standing: uint,
    registration-block: uint,
    is-active: bool
  }
)

(define-map peer-endorsements
  { borrower: principal, endorser: principal }
  {
    endorsement-weight: uint,
    endorsement-block: uint,
    is-active: bool
  }
)

(define-map loan-history
  { borrower: principal, loan-id: uint }
  {
    loan-amount: uint,
    repayment-status: (string-ascii 20),
    completion-block: uint,
    risk-score-at-time: uint
  }
)

(define-map community-metrics
  { region: (string-ascii 50) }
  {
    total-borrowers: uint,
    average-score: uint,
    success-rate: uint,
    economic-indicator: uint
  }
)

;; Data variables
(define-data-var next-loan-id uint u1)
(define-data-var minimum-endorsements uint u3)
(define-data-var max-risk-score uint u1000)

;; Private functions
(define-private (calculate-base-score (borrower principal))
  (let (
    (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) u0))
    (total-loans (get total-loans profile))
    (successful-repayments (get successful-repayments profile))
    (defaults (get defaults profile))
    (endorsement-count (get endorsement-count profile))
  )
    (if (is-eq total-loans u0)
      ;; New borrower base score calculation
      (+ u400 (* endorsement-count u50))
      ;; Existing borrower score calculation
      (let (
        (success-rate (if (> total-loans u0) (/ (* successful-repayments u100) total-loans) u0))
        (default-penalty (if (> defaults u0) (* defaults u100) u0))
        (endorsement-bonus (* endorsement-count u25))
      )
        (if (>= (+ u300 success-rate endorsement-bonus) default-penalty)
          (- (+ u300 success-rate endorsement-bonus) default-penalty)
          u100
        )
      )
    )
  )
)

(define-private (calculate-community-factor (borrower principal))
  (let (
    (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) u100))
    (community-standing (get community-standing profile))
    (endorsement-count (get endorsement-count profile))
  )
    (+ community-standing (* endorsement-count u10))
  )
)

(define-private (is-valid-endorser (endorser principal) (borrower principal))
  (and
    (not (is-eq endorser borrower))
    (is-some (map-get? borrower-profiles { borrower: endorser }))
    (is-none (map-get? peer-endorsements { borrower: borrower, endorser: endorser }))
  )
)

;; Public functions
(define-public (register-borrower (region (string-ascii 50)))
  (let (
    (borrower tx-sender)
    (current-block block-height)
  )
    (asserts! (is-none (map-get? borrower-profiles { borrower: borrower })) ERR-INVALID-BORROWER)
    (map-set borrower-profiles
      { borrower: borrower }
      {
        base-score: u400,
        endorsement-count: u0,
        total-loans: u0,
        successful-repayments: u0,
        defaults: u0,
        community-standing: u100,
        registration-block: current-block,
        is-active: true
      }
    )
    (ok borrower)
  )
)

(define-public (endorse-borrower (borrower principal) (weight uint))
  (let (
    (endorser tx-sender)
    (current-block block-height)
  )
    (asserts! (is-valid-endorser endorser borrower) ERR-INVALID-ENDORSER)
    (asserts! (and (>= weight u1) (<= weight u100)) ERR-INVALID-SCORE)
    (asserts! (is-none (map-get? peer-endorsements { borrower: borrower, endorser: endorser })) ERR-ALREADY-ENDORSED)
    
    ;; Add endorsement
    (map-set peer-endorsements
      { borrower: borrower, endorser: endorser }
      {
        endorsement-weight: weight,
        endorsement-block: current-block,
        is-active: true
      }
    )
    
    ;; Update borrower's endorsement count
    (let (
      (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) ERR-BORROWER-NOT-FOUND))
    )
      (map-set borrower-profiles
        { borrower: borrower }
        (merge profile { endorsement-count: (+ (get endorsement-count profile) u1) })
      )
    )
    (ok true)
  )
)

(define-public (record-loan-start (borrower principal) (amount uint))
  (let (
    (loan-id (var-get next-loan-id))
    (current-risk-score (calculate-risk-score borrower))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (is-some (map-get? borrower-profiles { borrower: borrower })) ERR-BORROWER-NOT-FOUND)
    
    ;; Record loan in history
    (map-set loan-history
      { borrower: borrower, loan-id: loan-id }
      {
        loan-amount: amount,
        repayment-status: "active",
        completion-block: u0,
        risk-score-at-time: current-risk-score
      }
    )
    
    ;; Update borrower total loans
    (let (
      (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) ERR-BORROWER-NOT-FOUND))
    )
      (map-set borrower-profiles
        { borrower: borrower }
        (merge profile { total-loans: (+ (get total-loans profile) u1) })
      )
    )
    
    ;; Increment loan ID
    (var-set next-loan-id (+ loan-id u1))
    (ok loan-id)
  )
)

(define-public (record-loan-completion (borrower principal) (loan-id uint) (successful bool))
  (let (
    (loan (unwrap! (map-get? loan-history { borrower: borrower, loan-id: loan-id }) ERR-INVALID-AMOUNT))
    (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) ERR-BORROWER-NOT-FOUND))
  )
    ;; Update loan record
    (map-set loan-history
      { borrower: borrower, loan-id: loan-id }
      (merge loan {
        repayment-status: (if successful "completed" "defaulted"),
        completion-block: block-height
      })
    )
    
    ;; Update borrower profile
    (if successful
      (map-set borrower-profiles
        { borrower: borrower }
        (merge profile {
          successful-repayments: (+ (get successful-repayments profile) u1),
          community-standing: (+ (get community-standing profile) u10)
        })
      )
      (map-set borrower-profiles
        { borrower: borrower }
        (merge profile {
          defaults: (+ (get defaults profile) u1),
          community-standing: (if (>= (get community-standing profile) u20)
                               (- (get community-standing profile) u20)
                               u0)
        })
      )
    )
    (ok true)
  )
)

(define-read-only (calculate-risk-score (borrower principal))
  (let (
    (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) u1000))
    (base-score (calculate-base-score borrower))
    (community-factor (calculate-community-factor borrower))
    (tenure-bonus (/ (- block-height (get registration-block profile)) u1000))
  )
    (let (
      (raw-score (+ base-score community-factor tenure-bonus))
    )
      (if (> raw-score (var-get max-risk-score))
        (var-get max-risk-score)
        raw-score
      )
    )
  )
)

(define-public (update-community-standing (borrower principal) (adjustment int))
  (let (
    (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) ERR-BORROWER-NOT-FOUND))
    (current-standing (get community-standing profile))
  )
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-eq tx-sender borrower)) ERR-UNAUTHORIZED)
    
    (let (
      (new-standing (if (>= adjustment 0)
                     (+ current-standing (to-uint adjustment))
                     (if (>= current-standing (to-uint (- 0 adjustment)))
                       (- current-standing (to-uint (- 0 adjustment)))
                       u0)))
    )
      (map-set borrower-profiles
        { borrower: borrower }
        (merge profile { community-standing: new-standing })
      )
      (ok new-standing)
    )
  )
)

;; Read-only functions
(define-read-only (get-borrower-profile (borrower principal))
  (map-get? borrower-profiles { borrower: borrower })
)

(define-read-only (get-endorsement (borrower principal) (endorser principal))
  (map-get? peer-endorsements { borrower: borrower, endorser: endorser })
)

(define-read-only (get-loan-record (borrower principal) (loan-id uint))
  (map-get? loan-history { borrower: borrower, loan-id: loan-id })
)

(define-read-only (get-community-metrics (region (string-ascii 50)))
  (map-get? community-metrics { region: region })
)

(define-read-only (check-endorsement-eligibility (borrower principal))
  (let (
    (profile (unwrap! (map-get? borrower-profiles { borrower: borrower }) false))
  )
    (>= (get endorsement-count profile) (var-get minimum-endorsements))
  )
)

(define-read-only (get-risk-assessment (borrower principal))
  (match (map-get? borrower-profiles { borrower: borrower })
    profile
    (let (
      (risk-score (calculate-risk-score borrower))
    )
      {
        borrower: borrower,
        risk-score: risk-score,
        endorsement-count: (get endorsement-count profile),
        success-rate: (if (> (get total-loans profile) u0)
                       (/ (* (get successful-repayments profile) u100) (get total-loans profile))
                       u0),
        community-standing: (get community-standing profile),
        is-eligible: (check-endorsement-eligibility borrower)
      }
    )
    {
      borrower: borrower,
      risk-score: u0,
      endorsement-count: u0,
      success-rate: u0,
      community-standing: u0,
      is-eligible: false
    }
  )
)


;; title: community-credit-scorer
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

