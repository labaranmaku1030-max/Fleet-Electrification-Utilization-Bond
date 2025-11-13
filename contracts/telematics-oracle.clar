;; title: telematics-oracle
;; version: 1.0.0
;; summary: GPS + OBD data oracle for EV fleet telematics
;; description: Processes and validates real-time vehicle data including GPS location,
;; OBD-II diagnostics, miles driven, kWh consumption, charging patterns, and uptime metrics

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-vehicle (err u101))
(define-constant err-invalid-data (err u102))
(define-constant err-unauthorized-oracle (err u103))
(define-constant err-vehicle-exists (err u104))
(define-constant err-no-data (err u105))

;; Conversion constants
(define-constant meters-to-miles u1609)
(define-constant wh-to-kwh u1000)

;; Data Variables
(define-data-var oracle-count uint u0)

;; Data Maps
(define-map authorized-oracles principal bool)

(define-map vehicles
  { vehicle-id: (string-ascii 50) }
  {
    owner: principal,
    vin: (string-ascii 17),
    make: (string-ascii 30),
    model: (string-ascii 30),
    year: uint,
    battery-capacity-kwh: uint,
    registered-at: uint,
    is-active: bool
  }
)

(define-map telematics-data
  { vehicle-id: (string-ascii 50), data-id: uint }
  {
    timestamp: uint,
    gps-latitude: int,
    gps-longitude: int,
    odometer-meters: uint,
    trip-distance-meters: uint,
    energy-consumed-wh: uint,
    battery-soc-percent: uint,
    speed-kmh: uint,
    is-charging: bool,
    charging-power-kw: uint,
    reported-by: principal,
    verified: bool
  }
)

(define-map vehicle-stats
  { vehicle-id: (string-ascii 50) }
  {
    total-miles: uint,
    total-kwh-consumed: uint,
    total-charging-sessions: uint,
    total-uptime-hours: uint,
    last-data-timestamp: uint,
    data-points-count: uint
  }
)

(define-map charging-sessions
  { vehicle-id: (string-ascii 50), session-id: uint }
  {
    start-timestamp: uint,
    end-timestamp: uint,
    start-soc: uint,
    end-soc: uint,
    energy-delivered-kwh: uint,
    peak-power-kw: uint,
    location-latitude: int,
    location-longitude: int
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-oracle)
  (default-to false (map-get? authorized-oracles tx-sender))
)

(define-private (calculate-miles-from-meters (meters uint))
  (/ (* meters u1000) meters-to-miles)
)

(define-private (calculate-kwh-from-wh (wh uint))
  (/ wh wh-to-kwh)
)

;; Public Functions
(define-public (authorize-oracle (oracle principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-set authorized-oracles oracle true))
  )
)

(define-public (revoke-oracle (oracle principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-delete authorized-oracles oracle))
  )
)

(define-public (register-vehicle
    (vehicle-id (string-ascii 50))
    (vin (string-ascii 17))
    (make (string-ascii 30))
    (model (string-ascii 30))
    (year uint)
    (battery-capacity-kwh uint)
  )
  (let
    (
      (existing-vehicle (map-get? vehicles { vehicle-id: vehicle-id }))
    )
    (asserts! (is-none existing-vehicle) err-vehicle-exists)
    (ok (map-set vehicles
      { vehicle-id: vehicle-id }
      {
        owner: tx-sender,
        vin: vin,
        make: make,
        model: model,
        year: year,
        battery-capacity-kwh: battery-capacity-kwh,
        registered-at: stacks-block-height,
        is-active: true
      }
    ))
  )
)

(define-public (deactivate-vehicle (vehicle-id (string-ascii 50)))
  (let
    (
      (vehicle (unwrap! (map-get? vehicles { vehicle-id: vehicle-id }) err-invalid-vehicle))
    )
    (asserts! (is-eq tx-sender (get owner vehicle)) err-owner-only)
    (ok (map-set vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle { is-active: false })
    ))
  )
)

(define-public (submit-telematics-data
    (vehicle-id (string-ascii 50))
    (gps-lat int)
    (gps-lon int)
    (odometer uint)
    (trip-distance uint)
    (energy-consumed uint)
    (battery-soc uint)
    (speed uint)
    (is-charging bool)
    (charging-power uint)
  )
  (let
    (
      (vehicle (unwrap! (map-get? vehicles { vehicle-id: vehicle-id }) err-invalid-vehicle))
      (stats (default-to
        { total-miles: u0, total-kwh-consumed: u0, total-charging-sessions: u0,
          total-uptime-hours: u0, last-data-timestamp: u0, data-points-count: u0 }
        (map-get? vehicle-stats { vehicle-id: vehicle-id })
      ))
      (data-id (get data-points-count stats))
    )
    (asserts! (is-authorized-oracle) err-unauthorized-oracle)
    (asserts! (get is-active vehicle) err-invalid-vehicle)
    (asserts! (<= battery-soc u100) err-invalid-data)
    
    (map-set telematics-data
      { vehicle-id: vehicle-id, data-id: data-id }
      {
        timestamp: stacks-block-height,
        gps-latitude: gps-lat,
        gps-longitude: gps-lon,
        odometer-meters: odometer,
        trip-distance-meters: trip-distance,
        energy-consumed-wh: energy-consumed,
        battery-soc-percent: battery-soc,
        speed-kmh: speed,
        is-charging: is-charging,
        charging-power-kw: charging-power,
        reported-by: tx-sender,
        verified: true
      }
    )
    
    (ok (map-set vehicle-stats
      { vehicle-id: vehicle-id }
      {
        total-miles: (+ (get total-miles stats) (calculate-miles-from-meters trip-distance)),
        total-kwh-consumed: (+ (get total-kwh-consumed stats) (calculate-kwh-from-wh energy-consumed)),
        total-charging-sessions: (get total-charging-sessions stats),
        total-uptime-hours: (get total-uptime-hours stats),
        last-data-timestamp: stacks-block-height,
        data-points-count: (+ data-id u1)
      }
    ))
  )
)

(define-public (record-charging-session
    (vehicle-id (string-ascii 50))
    (session-id uint)
    (start-time uint)
    (end-time uint)
    (start-soc uint)
    (end-soc uint)
    (energy-kwh uint)
    (peak-power uint)
    (lat int)
    (lon int)
  )
  (let
    (
      (vehicle (unwrap! (map-get? vehicles { vehicle-id: vehicle-id }) err-invalid-vehicle))
      (stats (unwrap! (map-get? vehicle-stats { vehicle-id: vehicle-id }) err-no-data))
    )
    (asserts! (is-authorized-oracle) err-unauthorized-oracle)
    (asserts! (get is-active vehicle) err-invalid-vehicle)
    
    (map-set charging-sessions
      { vehicle-id: vehicle-id, session-id: session-id }
      {
        start-timestamp: start-time,
        end-timestamp: end-time,
        start-soc: start-soc,
        end-soc: end-soc,
        energy-delivered-kwh: energy-kwh,
        peak-power-kw: peak-power,
        location-latitude: lat,
        location-longitude: lon
      }
    )
    
    (ok (map-set vehicle-stats
      { vehicle-id: vehicle-id }
      (merge stats { total-charging-sessions: (+ (get total-charging-sessions stats) u1) })
    ))
  )
)

;; Read-Only Functions
(define-read-only (get-vehicle (vehicle-id (string-ascii 50)))
  (map-get? vehicles { vehicle-id: vehicle-id })
)

(define-read-only (get-vehicle-stats (vehicle-id (string-ascii 50)))
  (map-get? vehicle-stats { vehicle-id: vehicle-id })
)

(define-read-only (get-telematics-data (vehicle-id (string-ascii 50)) (data-id uint))
  (map-get? telematics-data { vehicle-id: vehicle-id, data-id: data-id })
)

(define-read-only (get-charging-session (vehicle-id (string-ascii 50)) (session-id uint))
  (map-get? charging-sessions { vehicle-id: vehicle-id, session-id: session-id })
)

(define-read-only (is-oracle-authorized (oracle principal))
  (default-to false (map-get? authorized-oracles oracle))
)

(define-read-only (get-contract-owner)
  contract-owner
)

