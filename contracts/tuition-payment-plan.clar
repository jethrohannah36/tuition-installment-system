;; Tuition Installment System - Payment Plan Contract
;; Manages automated splitting of tuition into monthly micropayments

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-AMOUNT (err u101))
(define-constant ERR-INVALID-DURATION (err u102))
(define-constant ERR-PLAN-NOT-FOUND (err u103))
(define-constant ERR-PLAN-ALREADY-EXISTS (err u104))
(define-constant ERR-PAYMENT-TOO-LOW (err u105))
(define-constant ERR-PAYMENT-NOT-DUE (err u106))
(define-constant ERR-PLAN-COMPLETED (err u107))
(define-constant ERR-PLAN-DEFAULTED (err u108))
(define-constant ERR-INVALID-PARAMETERS (err u109))
(define-constant ERR-CALCULATION-ERROR (err u110))

;; Minimum and maximum values
(define-constant MIN-TUITION-AMOUNT u100000000) ;; 100 STX in microSTX
(define-constant MAX-TUITION-AMOUNT u100000000000) ;; 100,000 STX
(define-constant MIN-DURATION u3)
(define-constant MAX-DURATION u12)
(define-constant GRACE-PERIOD-BLOCKS u4320) ;; Approximately 30 days
(define-constant LATE-FEE-PERCENTAGE u5) ;; 5% late fee

;; Data Variables
(define-data-var institution-name (string-ascii 100) "")
(define-data-var late-fee-rate uint u5)
(define-data-var grace-period-blocks uint u4320)
(define-data-var total-plans-created uint u0)
(define-data-var total-payments-processed uint u0)
(define-data-var institution-initialized bool false)

;; Data Maps

;; Payment Plan Structure
(define-map payment-plans
  { student: principal }
  {
    total-tuition: uint,
    monthly-installment: uint,
    duration-months: uint,
    payments-made: uint,
    total-paid: uint,
    start-block: uint,
    last-payment-block: uint,
    next-due-block: uint,
    status: (string-ascii 20),
    late-fees-accrued: uint,
    enrollment-id: uint
  }
)

;; Individual Payment Records
(define-map payment-history
  { student: principal, payment-number: uint }
  {
    amount-paid: uint,
    payment-block: uint,
    late-fee: uint,
    was-late: bool,
    days-late: uint
  }
)

;; Student Account Status
(define-map student-accounts
  { student: principal }
  {
    total-plans: uint,
    completed-plans: uint,
    active-plan: bool,
    total-paid-lifetime: uint,
    current-balance: uint,
    good-standing: bool
  }
)

;; Plan Templates for different durations
(define-map plan-templates
  { duration: uint }
  {
    min-amount: uint,
    max-amount: uint,
    processing-fee: uint,
    enabled: bool
  }
)

;; Read-only functions

(define-read-only (get-payment-plan (student principal))
  (map-get? payment-plans { student: student })
)

(define-read-only (get-student-account (student principal))
  (map-get? student-accounts { student: student })
)

(define-read-only (get-payment-record (student principal) (payment-num uint))
  (map-get? payment-history { student: student, payment-number: payment-num })
)

(define-read-only (get-plan-template (duration uint))
  (map-get? plan-templates { duration: duration })
)

(define-read-only (calculate-monthly-installment (total-amount uint) (months uint))
  (ok (/ total-amount months))
)

(define-read-only (calculate-late-fee (installment-amount uint))
  (ok (/ (* installment-amount (var-get late-fee-rate)) u100))
)

(define-read-only (get-remaining-balance (student principal))
  (match (map-get? payment-plans { student: student })
    plan (ok (- (get total-tuition plan) (get total-paid plan)))
    ERR-PLAN-NOT-FOUND
  )
)

(define-read-only (get-next-payment-due (student principal))
  (match (map-get? payment-plans { student: student })
    plan (ok {
      due-block: (get next-due-block plan),
      amount: (get monthly-installment plan),
      payment-number: (+ (get payments-made plan) u1),
      is-overdue: (> burn-block-height (get next-due-block plan))
    })
    ERR-PLAN-NOT-FOUND
  )
)

(define-read-only (is-payment-overdue (student principal))
  (match (map-get? payment-plans { student: student })
    plan (ok (and 
      (> burn-block-height (get next-due-block plan))
      (is-eq (get status plan) "active")
    ))
    ERR-PLAN-NOT-FOUND
  )
)

(define-read-only (get-institution-info)
  (ok {
    name: (var-get institution-name),
    late-fee-rate: (var-get late-fee-rate),
    grace-period: (var-get grace-period-blocks),
    total-plans: (var-get total-plans-created),
    total-payments: (var-get total-payments-processed),
    initialized: (var-get institution-initialized)
  })
)

(define-read-only (get-contract-stats)
  (ok {
    total-plans-created: (var-get total-plans-created),
    total-payments-processed: (var-get total-payments-processed)
  })
)

;; Private functions

(define-private (blocks-per-month)
  u4320 ;; Approximately 30 days worth of blocks
)

(define-private (calculate-blocks-late (due-block uint) (current-block uint))
  (if (> current-block due-block)
    (- current-block due-block)
    u0
  )
)

(define-private (is-within-grace-period (blocks-late uint))
  (<= blocks-late (var-get grace-period-blocks))
)

(define-private (validate-duration (months uint))
  (and (>= months MIN-DURATION) (<= months MAX-DURATION))
)

(define-private (validate-tuition-amount (amount uint))
  (and (>= amount MIN-TUITION-AMOUNT) (<= amount MAX-TUITION-AMOUNT))
)

;; Public functions

(define-public (initialize-institution (name (string-ascii 100)) (late-fee uint) (grace-blocks uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get institution-initialized)) ERR-INVALID-PARAMETERS)
    (asserts! (and (> late-fee u0) (<= late-fee u20)) ERR-INVALID-PARAMETERS)
    (asserts! (> grace-blocks u0) ERR-INVALID-PARAMETERS)
    
    (var-set institution-name name)
    (var-set late-fee-rate late-fee)
    (var-set grace-period-blocks grace-blocks)
    (var-set institution-initialized true)
    
    ;; Initialize default plan templates
    (map-set plan-templates { duration: u3 } {
      min-amount: MIN-TUITION-AMOUNT,
      max-amount: MAX-TUITION-AMOUNT,
      processing-fee: u1000000,
      enabled: true
    })
    (map-set plan-templates { duration: u6 } {
      min-amount: MIN-TUITION-AMOUNT,
      max-amount: MAX-TUITION-AMOUNT,
      processing-fee: u2000000,
      enabled: true
    })
    (map-set plan-templates { duration: u9 } {
      min-amount: MIN-TUITION-AMOUNT,
      max-amount: MAX-TUITION-AMOUNT,
      processing-fee: u3000000,
      enabled: true
    })
    (map-set plan-templates { duration: u12 } {
      min-amount: MIN-TUITION-AMOUNT,
      max-amount: MAX-TUITION-AMOUNT,
      processing-fee: u4000000,
      enabled: true
    })
    
    (ok true)
  )
)

(define-public (enroll-student (total-tuition uint) (duration-months uint))
  (let
    (
      (student tx-sender)
      (monthly-amount (/ total-tuition duration-months))
      (current-block burn-block-height)
      (first-due-block (+ current-block (blocks-per-month)))
      (enrollment-id (+ (var-get total-plans-created) u1))
    )
    
    ;; Validations
    (asserts! (var-get institution-initialized) ERR-INVALID-PARAMETERS)
    (asserts! (validate-tuition-amount total-tuition) ERR-INVALID-AMOUNT)
    (asserts! (validate-duration duration-months) ERR-INVALID-DURATION)
    (asserts! (is-none (map-get? payment-plans { student: student })) ERR-PLAN-ALREADY-EXISTS)
    (asserts! (> monthly-amount u0) ERR-CALCULATION-ERROR)
    
    ;; Create payment plan
    (map-set payment-plans
      { student: student }
      {
        total-tuition: total-tuition,
        monthly-installment: monthly-amount,
        duration-months: duration-months,
        payments-made: u0,
        total-paid: u0,
        start-block: current-block,
        last-payment-block: u0,
        next-due-block: first-due-block,
        status: "active",
        late-fees-accrued: u0,
        enrollment-id: enrollment-id
      }
    )
    
    ;; Initialize or update student account
    (match (map-get? student-accounts { student: student })
      existing-account
        (map-set student-accounts
          { student: student }
          {
            total-plans: (+ (get total-plans existing-account) u1),
            completed-plans: (get completed-plans existing-account),
            active-plan: true,
            total-paid-lifetime: (get total-paid-lifetime existing-account),
            current-balance: total-tuition,
            good-standing: (get good-standing existing-account)
          }
        )
      (map-set student-accounts
        { student: student }
        {
          total-plans: u1,
          completed-plans: u0,
          active-plan: true,
          total-paid-lifetime: u0,
          current-balance: total-tuition,
          good-standing: true
        }
      )
    )
    
    (var-set total-plans-created enrollment-id)
    (ok enrollment-id)
  )
)

(define-public (make-payment (payment-amount uint))
  (let
    (
      (student tx-sender)
      (plan (unwrap! (map-get? payment-plans { student: student }) ERR-PLAN-NOT-FOUND))
      (current-block burn-block-height)
      (due-block (get next-due-block plan))
      (blocks-late (calculate-blocks-late due-block current-block))
      (is-late (and (> blocks-late u0) (not (is-within-grace-period blocks-late))))
      (late-fee (if is-late 
        (unwrap! (calculate-late-fee (get monthly-installment plan)) ERR-CALCULATION-ERROR)
        u0
      ))
      (required-payment (+ (get monthly-installment plan) late-fee))
      (payment-number (+ (get payments-made plan) u1))
      (new-total-paid (+ (get total-paid plan) payment-amount))
      (remaining-payments (- (get duration-months plan) payment-number))
    )
    
    ;; Validations
    (asserts! (is-eq (get status plan) "active") ERR-PLAN-COMPLETED)
    (asserts! (>= payment-amount required-payment) ERR-PAYMENT-TOO-LOW)
    (asserts! (<= current-block (+ due-block (var-get grace-period-blocks))) ERR-PAYMENT-NOT-DUE)
    
    ;; Record payment history
    (map-set payment-history
      { student: student, payment-number: payment-number }
      {
        amount-paid: payment-amount,
        payment-block: current-block,
        late-fee: late-fee,
        was-late: is-late,
        days-late: (/ blocks-late u144) ;; Approximate days
      }
    )
    
    ;; Update payment plan
    (map-set payment-plans
      { student: student }
      (merge plan {
        payments-made: payment-number,
        total-paid: new-total-paid,
        last-payment-block: current-block,
        next-due-block: (if (< payment-number (get duration-months plan))
          (+ current-block (blocks-per-month))
          u0
        ),
        status: (if (>= payment-number (get duration-months plan))
          "completed"
          "active"
        ),
        late-fees-accrued: (+ (get late-fees-accrued plan) late-fee)
      })
    )
    
    ;; Update student account
    (match (map-get? student-accounts { student: student })
      account
        (map-set student-accounts
          { student: student }
          (merge account {
            total-paid-lifetime: (+ (get total-paid-lifetime account) payment-amount),
            current-balance: (- (get total-tuition plan) new-total-paid),
            active-plan: (< payment-number (get duration-months plan)),
            completed-plans: (if (>= payment-number (get duration-months plan))
              (+ (get completed-plans account) u1)
              (get completed-plans account)
            )
          })
        )
      true
    )
    
    (var-set total-payments-processed (+ (var-get total-payments-processed) u1))
    (ok payment-number)
  )
)

(define-public (mark-plan-defaulted (student principal))
  (let
    (
      (plan (unwrap! (map-get? payment-plans { student: student }) ERR-PLAN-NOT-FOUND))
      (current-block burn-block-height)
      (due-block (get next-due-block plan))
      (blocks-overdue (calculate-blocks-late due-block current-block))
    )
    
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status plan) "active") ERR-PLAN-COMPLETED)
    (asserts! (> blocks-overdue (* (var-get grace-period-blocks) u2)) ERR-INVALID-PARAMETERS)
    
    (map-set payment-plans
      { student: student }
      (merge plan { status: "defaulted" })
    )
    
    (match (map-get? student-accounts { student: student })
      account
        (map-set student-accounts
          { student: student }
          (merge account {
            active-plan: false,
            good-standing: false
          })
        )
      true
    )
    
    (ok true)
  )
)

(define-public (update-late-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (and (> new-rate u0) (<= new-rate u20)) ERR-INVALID-PARAMETERS)
    (var-set late-fee-rate new-rate)
    (ok true)
  )
)

(define-public (update-grace-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> new-period u0) ERR-INVALID-PARAMETERS)
    (var-set grace-period-blocks new-period)
    (ok true)
  )
)


