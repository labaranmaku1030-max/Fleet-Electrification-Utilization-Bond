;; title: emissions-engine
;; version: 1.0.0
;; summary: Grid carbon intensity + ICE baseline displacement calculator
;; description: Calculates environmental impact and emissions reductions by integrating
;; grid carbon intensity, ICE baseline displacement, real-time emissions tracking,
;; carbon credit validation, and regional grid factor adjustments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-region (err u201))
(define-constant err-invalid-data (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-not-found (err u204))

;; Emissions factors (grams CO2 per unit)
(define-constant ice-baseline-g-co2-per-mile u404) ;; Average ICE vehicle
(define-constant ev-manufacturing-factor u50) ;; Upfront emissions factor

;; Conversion constants
(define-constant grams-to-kg u1000)
(define-constant kg-to-tons u1000)

;; Data Variables
(define-data-var total-carbon-credits-issued uint u0)
(define-data-var total-emissions-avoided-kg uint u0)

;; Data Maps
(define-map authorized-calculators principal bool)

(define-map regional-grid-factors
  { region-id: (string-ascii 10) }
  {
    carbon-intensity-g-co2-per-kwh: uint,
    renewable-percentage: uint,
    last-updated: uint,
    verified: bool
  }
)

(define-map vehicle-emissions
  { vehicle-id: (string-ascii 50) }
  {
    total-ev-emissions-kg: uint,
    total-ice-baseline-kg: uint,
    total-emissions-avoided-kg: uint,
    total-miles-tracked: uint,
    total-kwh-consumed: uint,
    carbon-credits-earned: uint,
    last-calculation: uint
  }
)

(define-map emissions-calculations
  { vehicle-id: (string-ascii 50), calc-id: uint }
  {
    timestamp: uint,
    period-miles: uint,
    period-kwh: uint,
    region-id: (string-ascii 10),
    grid-carbon-intensity: uint,
    ev-emissions-kg: uint,
    ice-baseline-kg: uint,
    emissions-avoided-kg: uint,
    calculated-by: principal
  }
)

(define-map carbon-credit-registry
  { credit-id: uint }
  {
    vehicle-id: (string-ascii 50),
    emissions-avoided-kg: uint,
    issued-at: uint,
    valid-until: uint,
    retired: bool,
    verification-hash: (string-ascii 64)
  }
)

(define-map displacement-reports
  { report-id: uint }
  {
    reporting-period-start: uint,
    reporting-period-end: uint,
    total-vehicles: uint,
    total-miles-displaced: uint,
    total-emissions-avoided-kg: uint,
    total-credits-issued: uint,
    verified: bool
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-calculator)
  (default-to false (map-get? authorized-calculators tx-sender))
)

(define-private (calculate-ev-emissions (kwh uint) (grid-intensity uint))
  (/ (* kwh grid-intensity) grams-to-kg)
)

(define-private (calculate-ice-baseline (miles uint))
  (/ (* miles ice-baseline-g-co2-per-mile) grams-to-kg)
)

(define-private (calculate-avoided-emissions (ice-baseline uint) (ev-emissions uint))
  (if (> ice-baseline ev-emissions)
    (- ice-baseline ev-emissions)
    u0
  )
)

;; Public Functions
(define-public (authorize-calculator (calculator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-set authorized-calculators calculator true))
  )
)

(define-public (revoke-calculator (calculator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-delete authorized-calculators calculator))
  )
)

(define-public (set-regional-grid-factor
    (region-id (string-ascii 10))
    (carbon-intensity uint)
    (renewable-pct uint)
  )
  (begin
    (asserts! (is-authorized-calculator) err-unauthorized)
    (asserts! (<= renewable-pct u100) err-invalid-data)
    (ok (map-set regional-grid-factors
      { region-id: region-id }
      {
        carbon-intensity-g-co2-per-kwh: carbon-intensity,
        renewable-percentage: renewable-pct,
        last-updated: stacks-block-height,
        verified: true
      }
    ))
  )
)

(define-public (calculate-emissions
    (vehicle-id (string-ascii 50))
    (calc-id uint)
    (miles uint)
    (kwh uint)
    (region-id (string-ascii 10))
  )
  (let
    (
      (grid-factor (unwrap! (map-get? regional-grid-factors { region-id: region-id }) err-invalid-region))
      (grid-intensity (get carbon-intensity-g-co2-per-kwh grid-factor))
      (ev-emissions (calculate-ev-emissions kwh grid-intensity))
      (ice-baseline (calculate-ice-baseline miles))
      (avoided (calculate-avoided-emissions ice-baseline ev-emissions))
      (current-stats (default-to
        { total-ev-emissions-kg: u0, total-ice-baseline-kg: u0,
          total-emissions-avoided-kg: u0, total-miles-tracked: u0,
          total-kwh-consumed: u0, carbon-credits-earned: u0, last-calculation: u0 }
        (map-get? vehicle-emissions { vehicle-id: vehicle-id })
      ))
    )
    (asserts! (is-authorized-calculator) err-unauthorized)
    
    (map-set emissions-calculations
      { vehicle-id: vehicle-id, calc-id: calc-id }
      {
        timestamp: stacks-block-height,
        period-miles: miles,
        period-kwh: kwh,
        region-id: region-id,
        grid-carbon-intensity: grid-intensity,
        ev-emissions-kg: ev-emissions,
        ice-baseline-kg: ice-baseline,
        emissions-avoided-kg: avoided,
        calculated-by: tx-sender
      }
    )
    
    (map-set vehicle-emissions
      { vehicle-id: vehicle-id }
      {
        total-ev-emissions-kg: (+ (get total-ev-emissions-kg current-stats) ev-emissions),
        total-ice-baseline-kg: (+ (get total-ice-baseline-kg current-stats) ice-baseline),
        total-emissions-avoided-kg: (+ (get total-emissions-avoided-kg current-stats) avoided),
        total-miles-tracked: (+ (get total-miles-tracked current-stats) miles),
        total-kwh-consumed: (+ (get total-kwh-consumed current-stats) kwh),
        carbon-credits-earned: (get carbon-credits-earned current-stats),
        last-calculation: stacks-block-height
      }
    )
    
    (var-set total-emissions-avoided-kg 
      (+ (var-get total-emissions-avoided-kg) avoided)
    )
    
    (ok avoided)
  )
)

(define-public (issue-carbon-credit
    (credit-id uint)
    (vehicle-id (string-ascii 50))
    (emissions-avoided uint)
    (valid-duration uint)
    (verification-hash (string-ascii 64))
  )
  (let
    (
      (vehicle-stats (unwrap! (map-get? vehicle-emissions { vehicle-id: vehicle-id }) err-not-found))
    )
    (asserts! (is-authorized-calculator) err-unauthorized)
    (asserts! (<= emissions-avoided (get total-emissions-avoided-kg vehicle-stats)) err-invalid-data)
    
    (map-set carbon-credit-registry
      { credit-id: credit-id }
      {
        vehicle-id: vehicle-id,
        emissions-avoided-kg: emissions-avoided,
        issued-at: stacks-block-height,
        valid-until: (+ stacks-block-height valid-duration),
        retired: false,
        verification-hash: verification-hash
      }
    )
    
    (map-set vehicle-emissions
      { vehicle-id: vehicle-id }
      (merge vehicle-stats {
        carbon-credits-earned: (+ (get carbon-credits-earned vehicle-stats) u1)
      })
    )
    
    (var-set total-carbon-credits-issued
      (+ (var-get total-carbon-credits-issued) u1)
    )
    
    (ok credit-id)
  )
)

(define-public (retire-carbon-credit (credit-id uint))
  (let
    (
      (credit (unwrap! (map-get? carbon-credit-registry { credit-id: credit-id }) err-not-found))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (not (get retired credit)) err-invalid-data)
    
    (ok (map-set carbon-credit-registry
      { credit-id: credit-id }
      (merge credit { retired: true })
    ))
  )
)

(define-public (create-displacement-report
    (report-id uint)
    (period-start uint)
    (period-end uint)
    (vehicle-count uint)
    (total-miles uint)
    (total-avoided uint)
    (credits-issued uint)
  )
  (begin
    (asserts! (is-authorized-calculator) err-unauthorized)
    (ok (map-set displacement-reports
      { report-id: report-id }
      {
        reporting-period-start: period-start,
        reporting-period-end: period-end,
        total-vehicles: vehicle-count,
        total-miles-displaced: total-miles,
        total-emissions-avoided-kg: total-avoided,
        total-credits-issued: credits-issued,
        verified: true
      }
    ))
  )
)

;; Read-Only Functions
(define-read-only (get-regional-grid-factor (region-id (string-ascii 10)))
  (map-get? regional-grid-factors { region-id: region-id })
)

(define-read-only (get-vehicle-emissions (vehicle-id (string-ascii 50)))
  (map-get? vehicle-emissions { vehicle-id: vehicle-id })
)

(define-read-only (get-emissions-calculation (vehicle-id (string-ascii 50)) (calc-id uint))
  (map-get? emissions-calculations { vehicle-id: vehicle-id, calc-id: calc-id })
)

(define-read-only (get-carbon-credit (credit-id uint))
  (map-get? carbon-credit-registry { credit-id: credit-id })
)

(define-read-only (get-displacement-report (report-id uint))
  (map-get? displacement-reports { report-id: report-id })
)

(define-read-only (get-total-credits-issued)
  (var-get total-carbon-credits-issued)
)

(define-read-only (get-total-emissions-avoided)
  (var-get total-emissions-avoided-kg)
)

(define-read-only (is-calculator-authorized (calculator principal))
  (default-to false (map-get? authorized-calculators calculator))
)

(define-read-only (get-contract-owner)
  contract-owner
)

