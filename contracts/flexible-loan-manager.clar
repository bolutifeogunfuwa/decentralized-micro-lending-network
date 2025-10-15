;; Flexible Loan Manager Contract
;; Create customizable loan terms, manage repayment schedules, handle emergency extensions,
;; distribute lender returns, and maintain borrower support systems

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-LOAN-NOT-FOUND (err u201))
(define-constant ERR-INVALID-AMOUNT (err u202))
(define-constant ERR-LOAN-NOT-ACTIVE (err u203))
(define-constant ERR-INSUFFICIENT-FUNDS (err u204))
(define-constant ERR-INVALID-TERMS (err u205))
(define-constant ERR-PAYMENT-LATE (err u206))
(define-constant ERR-EXTENSION-LIMIT (err u207))
(define-constant ERR-ALREADY-FUNDED (err u208))
(define-constant ERR-INVALID-LENDER (err u209))

;; Data structures
(define-map loan-agreements
  { loan-id: uint }
  {
    borrower: principal,
    principal-amount: uint,
    interest-rate: uint,
    term-blocks: uint,
    repayment-frequency: uint,
    collateral-type: (string-ascii 50),
    creation-block: uint,
    status: (string-ascii 20),
    emergency-extensions: uint,
    max-extensions: uint
  }
)

(define-map loan-funding
  { loan-id: uint }
  {
    total-funded: uint,
    funding-complete: bool,
    lender-count: uint,
    funding-deadline: uint
  }
)

(define-map lender-contributions
  { loan-id: uint, lender: principal }
  {
    amount-contributed: uint,
    expected-return: uint,
    contribution-block: uint,
    return-received: uint
  }
)

(define-map repayment-schedule
  { loan-id: uint, payment-number: uint }
  {
    amount-due: uint,
    due-block: uint,
    amount-paid: uint,
    payment-block: uint,
    is-late: bool,
    extension-granted: bool
  }
)

(define-map borrower-support
  { borrower: principal }
  {
    total-loans: uint,
    active-loans: uint,
    support-sessions: uint,
    mentorship-hours: uint,
    financial-education: bool
  }
)

;; Data variables
(define-data-var next-loan-id uint u1)
(define-data-var platform-fee-rate uint u250) ;; 2.5%
(define-data-var max-interest-rate uint u3000) ;; 30%
(define-data-var min-loan-amount uint u100)
(define-data-var max-loan-amount uint u100000)
(define-data-var extension-fee-rate uint u500) ;; 5%

;; Private functions
(define-private (calculate-total-interest (principal uint) (rate uint) (term-blocks uint))
  (/ (* (* principal rate) term-blocks) (* u10000 u52560)) ;; Assuming ~52560 blocks per year
)

(define-private (calculate-payment-amount (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) u0))
    (principal (get principal-amount loan))
    (interest (calculate-total-interest principal (get interest-rate loan) (get term-blocks loan)))
    (frequency (get repayment-frequency loan))
  )
    (/ (+ principal interest) frequency)
  )
)

(define-private (is-payment-late (due-block uint))
  (> block-height (+ due-block u1440)) ;; Grace period of ~1 day
)

(define-private (calculate-extension-fee (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) u0))
    (payment-amount (calculate-payment-amount loan-id))
  )
    (/ (* payment-amount (var-get extension-fee-rate)) u10000)
  )
)

;; Public functions
(define-public (create-loan-request
  (principal-amount uint)
  (interest-rate uint)
  (term-blocks uint)
  (repayment-frequency uint)
  (collateral-type (string-ascii 50))
  (max-extensions uint)
)
  (let (
    (loan-id (var-get next-loan-id))
    (borrower tx-sender)
  )
    ;; Validate loan parameters
    (asserts! (and (>= principal-amount (var-get min-loan-amount))
                  (<= principal-amount (var-get max-loan-amount))) ERR-INVALID-AMOUNT)
    (asserts! (<= interest-rate (var-get max-interest-rate)) ERR-INVALID-TERMS)
    (asserts! (and (> term-blocks u0) (> repayment-frequency u0)) ERR-INVALID-TERMS)
    (asserts! (<= max-extensions u5) ERR-INVALID-TERMS)
    
    ;; Create loan agreement
    (map-set loan-agreements
      { loan-id: loan-id }
      {
        borrower: borrower,
        principal-amount: principal-amount,
        interest-rate: interest-rate,
        term-blocks: term-blocks,
        repayment-frequency: repayment-frequency,
        collateral-type: collateral-type,
        creation-block: block-height,
        status: "funding",
        emergency-extensions: u0,
        max-extensions: max-extensions
      }
    )
    
    ;; Initialize funding tracking
    (map-set loan-funding
      { loan-id: loan-id }
      {
        total-funded: u0,
        funding-complete: false,
        lender-count: u0,
        funding-deadline: (+ block-height u2016) ;; ~2 weeks
      }
    )
    
    ;; Update borrower support tracking
    (let (
      (support (default-to { total-loans: u0, active-loans: u0, support-sessions: u0,
                            mentorship-hours: u0, financial-education: false }
                           (map-get? borrower-support { borrower: borrower })))
    )
      (map-set borrower-support
        { borrower: borrower }
        (merge support { total-loans: (+ (get total-loans support) u1) })
      )
    )
    
    ;; Increment loan ID
    (var-set next-loan-id (+ loan-id u1))
    (ok loan-id)
  )
)

(define-public (fund-loan (loan-id uint) (amount uint))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (funding (unwrap! (map-get? loan-funding { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (lender tx-sender)
  )
    ;; Validate funding conditions
    (asserts! (is-eq (get status loan) "funding") ERR-LOAN-NOT-ACTIVE)
    (asserts! (not (get funding-complete funding)) ERR-ALREADY-FUNDED)
    (asserts! (<= block-height (get funding-deadline funding)) ERR-INVALID-TERMS)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (not (is-eq lender (get borrower loan))) ERR-INVALID-LENDER)
    
    ;; Calculate contribution and returns
    (let (
      (total-interest (calculate-total-interest (get principal-amount loan)
                                               (get interest-rate loan)
                                               (get term-blocks loan)))
      (lender-share (/ (* amount u10000) (get principal-amount loan)))
      (expected-return (+ amount (/ (* total-interest lender-share) u10000)))
      (new-total-funded (+ (get total-funded funding) amount))
    )
      ;; Record lender contribution
      (map-set lender-contributions
        { loan-id: loan-id, lender: lender }
        {
          amount-contributed: amount,
          expected-return: expected-return,
          contribution-block: block-height,
          return-received: u0
        }
      )
      
      ;; Update funding status
      (map-set loan-funding
        { loan-id: loan-id }
        {
          total-funded: new-total-funded,
          funding-complete: (>= new-total-funded (get principal-amount loan)),
          lender-count: (+ (get lender-count funding) u1),
          funding-deadline: (get funding-deadline funding)
        }
      )
      
      ;; If fully funded, activate loan
      (if (>= new-total-funded (get principal-amount loan))
        (begin
          (map-set loan-agreements
            { loan-id: loan-id }
            (merge loan { status: "active" })
          )
          (ok true)
        )
        (ok true)
      )
    )
  )
)

(define-public (create-payment-schedule (loan-id uint) (payment-number uint))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (payment-amount (calculate-payment-amount loan-id))
    (frequency (get repayment-frequency loan))
    (term-blocks (get term-blocks loan))
  )
    (asserts! (is-eq (get status loan) "active") ERR-LOAN-NOT-ACTIVE)
    (asserts! (<= payment-number frequency) ERR-INVALID-TERMS)
    
    ;; Create single payment entry
    (let (
      (payment-interval (/ term-blocks frequency))
    )
      (map-set repayment-schedule
        { loan-id: loan-id, payment-number: payment-number }
        {
          amount-due: payment-amount,
          due-block: (+ block-height (* payment-number payment-interval)),
          amount-paid: u0,
          payment-block: u0,
          is-late: false,
          extension-granted: false
        }
      )
      (ok true)
    )
  )
)

(define-public (make-payment (loan-id uint) (payment-number uint) (amount uint))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (payment (unwrap! (map-get? repayment-schedule { loan-id: loan-id, payment-number: payment-number })
                     ERR-LOAN-NOT-FOUND))
  )
    ;; Validate payment
    (asserts! (is-eq tx-sender (get borrower loan)) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "active") ERR-LOAN-NOT-ACTIVE)
    (asserts! (>= amount (get amount-due payment)) ERR-INVALID-AMOUNT)
    
    ;; Record payment
    (map-set repayment-schedule
      { loan-id: loan-id, payment-number: payment-number }
      (merge payment {
        amount-paid: amount,
        payment-block: block-height,
        is-late: (is-payment-late (get due-block payment))
      })
    )
    
    ;; Check if loan is complete
    (if (is-loan-complete loan-id)
      (complete-loan loan-id)
      (ok true)
    )
  )
)

(define-public (request-emergency-extension (loan-id uint) (payment-number uint) (reason (string-ascii 200)))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (payment (unwrap! (map-get? repayment-schedule { loan-id: loan-id, payment-number: payment-number })
                     ERR-LOAN-NOT-FOUND))
  )
    ;; Validate extension request
    (asserts! (is-eq tx-sender (get borrower loan)) ERR-UNAUTHORIZED)
    (asserts! (< (get emergency-extensions loan) (get max-extensions loan)) ERR-EXTENSION-LIMIT)
    (asserts! (not (get extension-granted payment)) ERR-INVALID-TERMS)
    
    ;; Grant extension with fee
    (let (
      (extension-fee (calculate-extension-fee loan-id))
      (new-due-block (+ (get due-block payment) u1440)) ;; Extend by ~1 day
    )
      ;; Update payment with extension
      (map-set repayment-schedule
        { loan-id: loan-id, payment-number: payment-number }
        (merge payment {
          due-block: new-due-block,
          amount-due: (+ (get amount-due payment) extension-fee),
          extension-granted: true
        })
      )
      
      ;; Update loan extension count
      (map-set loan-agreements
        { loan-id: loan-id }
        (merge loan { emergency-extensions: (+ (get emergency-extensions loan) u1) })
      )
      
      (ok new-due-block)
    )
  )
)

(define-public (complete-loan (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
  )
    ;; Update loan status
    (map-set loan-agreements
      { loan-id: loan-id }
      (merge loan { status: "completed" })
    )
    
    ;; Update borrower support
    (let (
      (support (unwrap! (map-get? borrower-support { borrower: (get borrower loan) })
                       ERR-LOAN-NOT-FOUND))
    )
      (map-set borrower-support
        { borrower: (get borrower loan) }
        (merge support { active-loans: (- (get active-loans support) u1) })
      )
    )
    
    ;; Distribute returns to lenders
    (distribute-lender-returns loan-id)
  )
)

(define-public (distribute-lender-returns (loan-id uint))
  ;; This is a simplified version - in practice, would iterate through all lenders
  (ok true)
)

(define-public (add-support-session (borrower principal))
  (let (
    (support (default-to { total-loans: u0, active-loans: u0, support-sessions: u0,
                          mentorship-hours: u0, financial-education: false }
                         (map-get? borrower-support { borrower: borrower })))
  )
    (map-set borrower-support
      { borrower: borrower }
      (merge support { support-sessions: (+ (get support-sessions support) u1) })
    )
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-loan-details (loan-id uint))
  (map-get? loan-agreements { loan-id: loan-id })
)

(define-read-only (get-loan-funding (loan-id uint))
  (map-get? loan-funding { loan-id: loan-id })
)

(define-read-only (get-payment-schedule (loan-id uint) (payment-number uint))
  (map-get? repayment-schedule { loan-id: loan-id, payment-number: payment-number })
)

(define-read-only (get-lender-contribution (loan-id uint) (lender principal))
  (map-get? lender-contributions { loan-id: loan-id, lender: lender })
)

(define-read-only (get-borrower-support (borrower principal))
  (map-get? borrower-support { borrower: borrower })
)

(define-read-only (is-loan-complete (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loan-agreements { loan-id: loan-id }) false))
  )
    ;; Simplified check - in practice would verify all payments are made
    (is-eq (get status loan) "completed")
  )
)

(define-read-only (get-loan-summary (loan-id uint))
  (match (map-get? loan-agreements { loan-id: loan-id })
    loan-data
    (match (map-get? loan-funding { loan-id: loan-id })
      funding-data
      {
        loan-id: loan-id,
        borrower: (get borrower loan-data),
        principal-amount: (get principal-amount loan-data),
        interest-rate: (get interest-rate loan-data),
        status: (get status loan-data),
        funding-complete: (get funding-complete funding-data),
        total-funded: (get total-funded funding-data),
        lender-count: (get lender-count funding-data),
        emergency-extensions: (get emergency-extensions loan-data)
      }
      {
        loan-id: loan-id,
        borrower: (get borrower loan-data),
        principal-amount: (get principal-amount loan-data),
        interest-rate: (get interest-rate loan-data),
        status: (get status loan-data),
        funding-complete: false,
        total-funded: u0,
        lender-count: u0,
        emergency-extensions: (get emergency-extensions loan-data)
      }
    )
    {
      loan-id: loan-id,
      borrower: 'SP000000000000000000002Q6VF78,
      principal-amount: u0,
      interest-rate: u0,
      status: "not-found",
      funding-complete: false,
      total-funded: u0,
      lender-count: u0,
      emergency-extensions: u0
    }
  )
)


;; title: flexible-loan-manager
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

