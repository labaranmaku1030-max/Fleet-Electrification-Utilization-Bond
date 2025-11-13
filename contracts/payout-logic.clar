;; title: payout-logic
;; version: 1.0.0
;; summary: Performance-based bond distributions and incentive management
;; description: Manages bond distributions, performance-based bonus calculations,
;; depot peak avoidance rewards, uptime target verification, automated payout distribution,
;; and threshold/milestone tracking for EV fleet financing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-invalid-bond (err u301))
(define-constant err-invalid-amount (err u302))
(define-constant err-insufficient-balance (err u303))
(define-constant err-unauthorized (err u304))
(define-constant err-not-found (err u305))
(define-constant err-already-claimed (err u306))
(define-constant err-milestone-not-met (err u307))

;; Performance tiers (basis points: 100 = 1%)
(define-constant tier-bronze-threshold u1000) ;; 10% bonus
(define-constant tier-silver-threshold u2000) ;; 20% bonus
(define-constant tier-gold-threshold u3000)   ;; 30% bonus

;; Bonus multipliers (basis points)
(define-constant peak-avoidance-bonus u500)   ;; 5% bonus
(define-constant uptime-excellence-bonus u750) ;; 7.5% bonus
(define-constant emissions-leader-bonus u1000) ;; 10% bonus

;; Data Variables
(define-data-var total-bonds-issued uint u0)
(define-data-var total-payouts-distributed uint u0)
(define-data-var contract-balance uint u0)

;; Data Maps
(define-map authorized-administrators principal bool)

(define-map bonds
  { bond-id: uint }
  {
    issuer: principal,
    vehicle-id: (string-ascii 50),
    principal-amount: uint,
    target-miles: uint,
    target-emissions-reduction: uint,
    target-uptime-percent: uint,
    issued-at: uint,
    maturity-date: uint,
    is-active: bool
  }
)

(define-map bond-performance
  { bond-id: uint }
  {
    actual-miles: uint,
    actual-emissions-reduction: uint,
    actual-uptime-percent: uint,
    peak-avoidance-events: uint,
    performance-score: uint,
    bonus-earned: uint,
    last-updated: uint
  }
)

(define-map payouts
  { bond-id: uint, payout-id: uint }
  {
    amount: uint,
    bonus-amount: uint,
    reason: (string-ascii 100),
    paid-at: uint,
    recipient: principal,
    claimed: bool
  }
)

(define-map milestones
  { bond-id: uint, milestone-id: uint }
  {
    description: (string-ascii 100),
    target-value: uint,
    actual-value: uint,
    reward-amount: uint,
    achieved: bool,
    achieved-at: uint
  }
)

(define-map uptime-tracking
  { vehicle-id: (string-ascii 50), period-id: uint }
  {
    period-start: uint,
    period-end: uint,
    operational-hours: uint,
    total-hours: uint,
    uptime-percent: uint,
    verified: bool
  }
)

(define-map peak-events
  { vehicle-id: (string-ascii 50), event-id: uint }
  {
    event-date: uint,
    peak-window-start: uint,
    peak-window-end: uint,
    avoided: bool,
    charging-deferred: bool,
    reward-earned: uint
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-admin)
  (default-to false (map-get? authorized-administrators tx-sender))
)

(define-private (calculate-performance-score
    (miles-percent uint)
    (emissions-percent uint)
    (uptime-percent uint)
  )
  (/ (+ miles-percent emissions-percent uptime-percent) u3)
)

(define-private (calculate-bonus-tier (performance-score uint))
  (if (>= performance-score tier-gold-threshold)
    tier-gold-threshold
    (if (>= performance-score tier-silver-threshold)
      tier-silver-threshold
      (if (>= performance-score tier-bronze-threshold)
        tier-bronze-threshold
        u0
      )
    )
  )
)

(define-private (apply-bonus (base-amount uint) (bonus-bps uint))
  (+ base-amount (/ (* base-amount bonus-bps) u10000))
)

;; Public Functions
(define-public (authorize-admin (admin principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-set authorized-administrators admin true))
  )
)

(define-public (revoke-admin (admin principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-delete authorized-administrators admin))
  )
)

(define-public (issue-bond
    (bond-id uint)
    (vehicle-id (string-ascii 50))
    (principal-amt uint)
    (target-miles uint)
    (target-emissions uint)
    (target-uptime uint)
    (duration-blocks uint)
  )
  (begin
    (asserts! (is-authorized-admin) err-unauthorized)
    (asserts! (> principal-amt u0) err-invalid-amount)
    
    (map-set bonds
      { bond-id: bond-id }
      {
        issuer: tx-sender,
        vehicle-id: vehicle-id,
        principal-amount: principal-amt,
        target-miles: target-miles,
        target-emissions-reduction: target-emissions,
        target-uptime-percent: target-uptime,
        issued-at: stacks-block-height,
        maturity-date: (+ stacks-block-height duration-blocks),
        is-active: true
      }
    )
    
    (map-set bond-performance
      { bond-id: bond-id }
      {
        actual-miles: u0,
        actual-emissions-reduction: u0,
        actual-uptime-percent: u0,
        peak-avoidance-events: u0,
        performance-score: u0,
        bonus-earned: u0,
        last-updated: stacks-block-height
      }
    )
    
    (var-set total-bonds-issued (+ (var-get total-bonds-issued) u1))
    (ok bond-id)
  )
)

(define-public (update-bond-performance
    (bond-id uint)
    (miles uint)
    (emissions uint)
    (uptime uint)
    (peak-events-count uint)
  )
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-invalid-bond))
      (miles-pct (/ (* miles u10000) (get target-miles bond)))
      (emissions-pct (/ (* emissions u10000) (get target-emissions-reduction bond)))
      (uptime-pct (/ (* uptime u10000) (get target-uptime-percent bond)))
      (perf-score (calculate-performance-score miles-pct emissions-pct uptime-pct))
      (bonus-tier (calculate-bonus-tier perf-score))
    )
    (asserts! (is-authorized-admin) err-unauthorized)
    (asserts! (get is-active bond) err-invalid-bond)
    
    (ok (map-set bond-performance
      { bond-id: bond-id }
      {
        actual-miles: miles,
        actual-emissions-reduction: emissions,
        actual-uptime-percent: uptime,
        peak-avoidance-events: peak-events-count,
        performance-score: perf-score,
        bonus-earned: bonus-tier,
        last-updated: stacks-block-height
      }
    ))
  )
)

(define-public (create-payout
    (bond-id uint)
    (payout-id uint)
    (base-amount uint)
    (reason (string-ascii 100))
    (recipient principal)
  )
  (let
    (
      (bond (unwrap! (map-get? bonds { bond-id: bond-id }) err-invalid-bond))
      (performance (unwrap! (map-get? bond-performance { bond-id: bond-id }) err-not-found))
      (bonus-amount (/ (* base-amount (get bonus-earned performance)) u10000))
      (total-payout (+ base-amount bonus-amount))
    )
    (asserts! (is-authorized-admin) err-unauthorized)
    (asserts! (get is-active bond) err-invalid-bond)
    (asserts! (<= total-payout (var-get contract-balance)) err-insufficient-balance)
    
    (map-set payouts
      { bond-id: bond-id, payout-id: payout-id }
      {
        amount: base-amount,
        bonus-amount: bonus-amount,
        reason: reason,
        paid-at: stacks-block-height,
        recipient: recipient,
        claimed: false
      }
    )
    
    (ok total-payout)
  )
)

(define-public (claim-payout (bond-id uint) (payout-id uint))
  (let
    (
      (payout (unwrap! (map-get? payouts { bond-id: bond-id, payout-id: payout-id }) err-not-found))
      (total-amount (+ (get amount payout) (get bonus-amount payout)))
    )
    (asserts! (is-eq tx-sender (get recipient payout)) err-unauthorized)
    (asserts! (not (get claimed payout)) err-already-claimed)
    
    (map-set payouts
      { bond-id: bond-id, payout-id: payout-id }
      (merge payout { claimed: true })
    )
    
    (var-set contract-balance (- (var-get contract-balance) total-amount))
    (var-set total-payouts-distributed (+ (var-get total-payouts-distributed) total-amount))
    
    (ok total-amount)
  )
)

(define-public (set-milestone
    (bond-id uint)
    (milestone-id uint)
    (description (string-ascii 100))
    (target uint)
    (reward uint)
  )
  (begin
    (asserts! (is-authorized-admin) err-unauthorized)
    (ok (map-set milestones
      { bond-id: bond-id, milestone-id: milestone-id }
      {
        description: description,
        target-value: target,
        actual-value: u0,
        reward-amount: reward,
        achieved: false,
        achieved-at: u0
      }
    ))
  )
)

(define-public (verify-milestone (bond-id uint) (milestone-id uint) (actual-value uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones { bond-id: bond-id, milestone-id: milestone-id }) err-not-found))
    )
    (asserts! (is-authorized-admin) err-unauthorized)
    (asserts! (>= actual-value (get target-value milestone)) err-milestone-not-met)
    
    (ok (map-set milestones
      { bond-id: bond-id, milestone-id: milestone-id }
      (merge milestone {
        actual-value: actual-value,
        achieved: true,
        achieved-at: stacks-block-height
      })
    ))
  )
)

(define-public (record-uptime
    (vehicle-id (string-ascii 50))
    (period-id uint)
    (start uint)
    (end uint)
    (operational uint)
    (total uint)
  )
  (let
    (
      (uptime-pct (/ (* operational u100) total))
    )
    (asserts! (is-authorized-admin) err-unauthorized)
    (ok (map-set uptime-tracking
      { vehicle-id: vehicle-id, period-id: period-id }
      {
        period-start: start,
        period-end: end,
        operational-hours: operational,
        total-hours: total,
        uptime-percent: uptime-pct,
        verified: true
      }
    ))
  )
)

(define-public (record-peak-event
    (vehicle-id (string-ascii 50))
    (event-id uint)
    (event-date uint)
    (window-start uint)
    (window-end uint)
    (avoided bool)
  )
  (let
    (
      (reward (if avoided peak-avoidance-bonus u0))
    )
    (asserts! (is-authorized-admin) err-unauthorized)
    (ok (map-set peak-events
      { vehicle-id: vehicle-id, event-id: event-id }
      {
        event-date: event-date,
        peak-window-start: window-start,
        peak-window-end: window-end,
        avoided: avoided,
        charging-deferred: avoided,
        reward-earned: reward
      }
    ))
  )
)

(define-public (fund-contract (amount uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set contract-balance (+ (var-get contract-balance) amount))
    (ok (var-get contract-balance))
  )
)

;; Read-Only Functions
(define-read-only (get-bond (bond-id uint))
  (map-get? bonds { bond-id: bond-id })
)

(define-read-only (get-bond-performance (bond-id uint))
  (map-get? bond-performance { bond-id: bond-id })
)

(define-read-only (get-payout (bond-id uint) (payout-id uint))
  (map-get? payouts { bond-id: bond-id, payout-id: payout-id })
)

(define-read-only (get-milestone (bond-id uint) (milestone-id uint))
  (map-get? milestones { bond-id: bond-id, milestone-id: milestone-id })
)

(define-read-only (get-uptime (vehicle-id (string-ascii 50)) (period-id uint))
  (map-get? uptime-tracking { vehicle-id: vehicle-id, period-id: period-id })
)

(define-read-only (get-peak-event (vehicle-id (string-ascii 50)) (event-id uint))
  (map-get? peak-events { vehicle-id: vehicle-id, event-id: event-id })
)

(define-read-only (get-contract-balance)
  (var-get contract-balance)
)

(define-read-only (get-total-bonds-issued)
  (var-get total-bonds-issued)
)

(define-read-only (get-total-payouts)
  (var-get total-payouts-distributed)
)

(define-read-only (is-admin-authorized (admin principal))
  (default-to false (map-get? authorized-administrators admin))
)

(define-read-only (get-contract-owner)
  contract-owner
)

