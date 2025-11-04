;; emission-tracker.clar
;; A smart contract for tracking carbon emissions and offsets

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-USER-NOT-FOUND (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-INVALID-CATEGORY (err u103))
(define-constant ERR-ACTIVITY-NOT-FOUND (err u104))
(define-constant ERR-BUDGET-NOT-FOUND (err u105))
(define-constant ERR-INVALID-PERIOD (err u106))

;; Activity category constants
(define-constant CAT-TRANSPORTATION u1)
(define-constant CAT-ENERGY u2)
(define-constant CAT-FOOD u3)
(define-constant CAT-SHOPPING u4)
(define-constant CAT-WASTE u5)

;; Emission factors (kg CO2e per unit)
(define-constant FACTOR-CAR-KM u200)  ;; 0.2 kg per km (stored as 200 for precision)
(define-constant FACTOR-ELECTRICITY-KWH u500)  ;; 0.5 kg per kWh
(define-constant FACTOR-GAS-KWH u200)  ;; 0.2 kg per kWh
(define-constant PRECISION u1000)  ;; Divide by this for actual values

;; Data Variables
(define-data-var activity-nonce uint u0)
(define-data-var offset-nonce uint u0)
(define-data-var total-users uint u0)
(define-data-var total-global-emissions uint u0)
(define-data-var total-global-offsets uint u0)

;; Data Maps
(define-map user-profiles
  { user: principal }
  {
    total-emissions: uint,
    total-offsets: uint,
    activity-count: uint,
    joined-at: uint,
    share-data: bool
  }
)

(define-map activities
  { activity-id: uint }
  {
    user: principal,
    category: uint,
    amount: uint,
    emissions: uint,
    description: (string-ascii 200),
    recorded-at: uint
  }
)

(define-map carbon-budgets
  { user: principal, period: uint }
  {
    budget-amount: uint,
    period-start: uint,
    period-end: uint,
    actual-emissions: uint,
    is-active: bool
  }
)

(define-map carbon-offsets
  { offset-id: uint }
  {
    user: principal,
    amount: uint,
    offset-type: (string-ascii 100),
    description: (string-ascii 300),
    verified: bool,
    recorded-at: uint
  }
)

(define-map user-activity-history
  { user: principal, activity-index: uint }
  { activity-id: uint }
)

(define-map emission-factors
  { category: uint }
  { factor: uint }
)

(define-map administrators
  { admin: principal }
  { is-admin: bool }
)

;; Private Functions

(define-private (is-admin (account principal))
  (default-to false (get is-admin (map-get? administrators { admin: account })))
)

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (calculate-emissions (category uint) (amount uint))
  (let
    (
      (factor (get-emission-factor category))
    )
    (/ (* amount factor) PRECISION)
  )
)

(define-private (get-emission-factor (category uint))
  (if (is-eq category CAT-TRANSPORTATION)
    FACTOR-CAR-KM
    (if (is-eq category CAT-ENERGY)
      FACTOR-ELECTRICITY-KWH
      (if (is-eq category CAT-FOOD)
        u300  ;; 0.3 kg per meal
        (if (is-eq category CAT-SHOPPING)
          u1000  ;; 1 kg per purchase
          u500  ;; 0.5 kg for waste
        )
      )
    )
  )
)

;; Public Functions

;; Create user profile
(define-public (create-user-profile)
  (let
    (
      (existing-profile (map-get? user-profiles { user: tx-sender }))
    )
    (asserts! (is-none existing-profile) ERR-NOT-AUTHORIZED)
    (map-set user-profiles
      { user: tx-sender }
      {
        total-emissions: u0,
        total-offsets: u0,
        activity-count: u0,
        joined-at: stacks-block-height,
        share-data: false
      }
    )
    (var-set total-users (+ (var-get total-users) u1))
    (ok true)
  )
)

;; Log an activity with emissions
(define-public (log-activity (category uint) (amount uint) (description (string-ascii 200)))
  (let
    (
      (new-activity-id (+ (var-get activity-nonce) u1))
      (profile (unwrap! (map-get? user-profiles { user: tx-sender }) ERR-USER-NOT-FOUND))
      (emissions (calculate-emissions category amount))
      (activity-index (get activity-count profile))
    )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (and (>= category u1) (<= category u5)) ERR-INVALID-CATEGORY)
    
    ;; Create activity record
    (map-set activities
      { activity-id: new-activity-id }
      {
        user: tx-sender,
        category: category,
        amount: amount,
        emissions: emissions,
        description: description,
        recorded-at: stacks-block-height
      }
    )
    
    ;; Link activity to user history
    (map-set user-activity-history
      { user: tx-sender, activity-index: activity-index }
      { activity-id: new-activity-id }
    )
    
    ;; Update user profile
    (map-set user-profiles
      { user: tx-sender }
      (merge profile {
        total-emissions: (+ (get total-emissions profile) emissions),
        activity-count: (+ activity-index u1)
      })
    )
    
    ;; Update global stats
    (var-set total-global-emissions (+ (var-get total-global-emissions) emissions))
    (var-set activity-nonce new-activity-id)
    (ok new-activity-id)
  )
)

;; Set carbon budget
(define-public (set-carbon-budget (period uint) (budget-amount uint) (period-start uint) (period-end uint))
  (let
    (
      (profile (unwrap! (map-get? user-profiles { user: tx-sender }) ERR-USER-NOT-FOUND))
    )
    (asserts! (> budget-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (< period-start period-end) ERR-INVALID-PERIOD)
    
    (map-set carbon-budgets
      { user: tx-sender, period: period }
      {
        budget-amount: budget-amount,
        period-start: period-start,
        period-end: period-end,
        actual-emissions: u0,
        is-active: true
      }
    )
    (ok true)
  )
)

;; Record carbon offset
(define-public (record-offset (amount uint) (offset-type (string-ascii 100)) (description (string-ascii 300)))
  (let
    (
      (new-offset-id (+ (var-get offset-nonce) u1))
      (profile (unwrap! (map-get? user-profiles { user: tx-sender }) ERR-USER-NOT-FOUND))
    )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    (map-set carbon-offsets
      { offset-id: new-offset-id }
      {
        user: tx-sender,
        amount: amount,
        offset-type: offset-type,
        description: description,
        verified: false,
        recorded-at: stacks-block-height
      }
    )
    
    (map-set user-profiles
      { user: tx-sender }
      (merge profile {
        total-offsets: (+ (get total-offsets profile) amount)
      })
    )
    
    (var-set total-global-offsets (+ (var-get total-global-offsets) amount))
    (var-set offset-nonce new-offset-id)
    (ok new-offset-id)
  )
)

;; Verify carbon offset (admin only)
(define-public (verify-offset (offset-id uint))
  (let
    (
      (offset (unwrap! (map-get? carbon-offsets { offset-id: offset-id }) ERR-ACTIVITY-NOT-FOUND))
    )
    (asserts! (or (is-admin tx-sender) (is-contract-owner)) ERR-NOT-AUTHORIZED)
    (map-set carbon-offsets
      { offset-id: offset-id }
      (merge offset { verified: true })
    )
    (ok true)
  )
)

;; Toggle data sharing
(define-public (toggle-data-sharing (share bool))
  (let
    (
      (profile (unwrap! (map-get? user-profiles { user: tx-sender }) ERR-USER-NOT-FOUND))
    )
    (map-set user-profiles
      { user: tx-sender }
      (merge profile { share-data: share })
    )
    (ok true)
  )
)

;; Update emission factor (admin only)
(define-public (update-emission-factor (category uint) (new-factor uint))
  (begin
    (asserts! (or (is-admin tx-sender) (is-contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= category u1) (<= category u5)) ERR-INVALID-CATEGORY)
    (map-set emission-factors
      { category: category }
      { factor: new-factor }
    )
    (ok true)
  )
)

;; Add administrator
(define-public (add-administrator (new-admin principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set administrators
      { admin: new-admin }
      { is-admin: true }
    )
    (ok true)
  )
)

;; Remove administrator
(define-public (remove-administrator (admin-to-remove principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set administrators
      { admin: admin-to-remove }
      { is-admin: false }
    )
    (ok true)
  )
)

;; Read-Only Functions

;; Get user profile
(define-read-only (get-user-profile (user principal))
  (ok (map-get? user-profiles { user: user }))
)

;; Get user total emissions
(define-read-only (get-user-emissions (user principal))
  (ok (get total-emissions (default-to 
    { total-emissions: u0, total-offsets: u0, activity-count: u0, joined-at: u0, share-data: false }
    (map-get? user-profiles { user: user }))))
)

;; Get user net emissions (emissions - offsets)
(define-read-only (get-net-emissions (user principal))
  (let
    (
      (profile (unwrap! (map-get? user-profiles { user: user }) ERR-USER-NOT-FOUND))
      (emissions (get total-emissions profile))
      (offsets (get total-offsets profile))
    )
    (ok (if (> emissions offsets)
      (- emissions offsets)
      u0
    ))
  )
)

;; Get activity by ID
(define-read-only (get-activity (activity-id uint))
  (ok (map-get? activities { activity-id: activity-id }))
)

;; Get user activity by index
(define-read-only (get-user-activity (user principal) (activity-index uint))
  (let
    (
      (activity-link (map-get? user-activity-history { user: user, activity-index: activity-index }))
    )
    (match activity-link
      link (ok (map-get? activities { activity-id: (get activity-id link) }))
      (ok none)
    )
  )
)

;; Get carbon budget status
(define-read-only (get-budget-status (user principal) (period uint))
  (ok (map-get? carbon-budgets { user: user, period: period }))
)

;; Get offset by ID
(define-read-only (get-offset (offset-id uint))
  (ok (map-get? carbon-offsets { offset-id: offset-id }))
)

;; Get global average emissions
(define-read-only (get-global-average)
  (let
    (
      (total-users-count (var-get total-users))
    )
    (ok (if (> total-users-count u0)
      (/ (var-get total-global-emissions) total-users-count)
      u0
    ))
  )
)

;; Compare user with average
(define-read-only (compare-with-average (user principal))
  (let
    (
      (profile (unwrap! (map-get? user-profiles { user: user }) ERR-USER-NOT-FOUND))
      (user-emissions (get total-emissions profile))
      (average (unwrap-panic (get-global-average)))
    )
    (ok {
      user-emissions: user-emissions,
      global-average: average,
      difference: (if (> user-emissions average)
        (- user-emissions average)
        (- average user-emissions)),
      is-below-average: (< user-emissions average)
    })
  )
)

;; Check if admin
(define-read-only (check-admin (account principal))
  (ok (is-admin account))
)

;; Get total users
(define-read-only (get-total-users)
  (ok (var-get total-users))
)

;; Get total global emissions
(define-read-only (get-total-global-emissions)
  (ok (var-get total-global-emissions))
)

;; Get total global offsets
(define-read-only (get-total-global-offsets)
  (ok (var-get total-global-offsets))
)

;; Get total activities
(define-read-only (get-total-activities)
  (ok (var-get activity-nonce))
)

;; Get total offsets recorded
(define-read-only (get-total-offsets-count)
  (ok (var-get offset-nonce))
)

