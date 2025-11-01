;; Cold Chain Monitor Smart Contract
;; Temperature-sensitive medication tracking system

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-TEMPERATURE (err u103))
(define-constant ERR-SHIPMENT-COMPLETED (err u104))
(define-constant ERR-TEMPERATURE-VIOLATION (err u105))
(define-constant ERR-INVALID-STATUS (err u106))
(define-constant ERR-NOT-HANDLER (err u107))

;; Data Variables
(define-data-var shipment-id-nonce uint u0)
(define-data-var temperature-reading-nonce uint u0)
(define-data-var alert-id-nonce uint u0)
(define-data-var custody-transfer-nonce uint u0)

;; Data Maps

;; Shipments
(define-map shipments
    { shipment-id: uint }
    {
        product-name: (string-ascii 100),
        origin: (string-ascii 100),
        destination: (string-ascii 100),
        min-temp: int,
        max-temp: int,
        current-handler: principal,
        status: (string-ascii 20),
        created-at: uint,
        completed-at: (optional uint),
        is-compliant: bool,
        total-violations: uint
    }
)

;; Authorized Handlers
(define-map authorized-handlers
    { handler-address: principal }
    {
        name: (string-ascii 100),
        organization: (string-ascii 100),
        credential-type: (string-ascii 50),
        authorized-date: uint,
        is-active: bool
    }
)

;; Temperature Readings
(define-map temperature-readings
    { reading-id: uint }
    {
        shipment-id: uint,
        temperature: int,
        location: (string-ascii 100),
        recorded-by: principal,
        recorded-at: uint,
        is-compliant: bool
    }
)

;; Temperature Alerts
(define-map temperature-alerts
    { alert-id: uint }
    {
        shipment-id: uint,
        reading-id: uint,
        alert-type: (string-ascii 50),
        severity: (string-ascii 20),
        triggered-at: uint,
        acknowledged-by: (optional principal),
        acknowledged-at: (optional uint),
        resolved-by: (optional principal),
        resolved-at: (optional uint),
        resolution-notes: (optional (string-ascii 200)),
        status: (string-ascii 20)
    }
)

;; Custody Transfers
(define-map custody-transfers
    { transfer-id: uint }
    {
        shipment-id: uint,
        from-handler: principal,
        to-handler: principal,
        location: (string-ascii 100),
        transfer-time: uint,
        notes: (string-ascii 200)
    }
)

;; Shipment Reading Counter
(define-map shipment-reading-count
    { shipment-id: uint }
    { count: uint }
)

;; Read-only functions

(define-read-only (get-shipment (shipment-id uint))
    (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-temperature-reading (reading-id uint))
    (map-get? temperature-readings { reading-id: reading-id })
)

(define-read-only (get-alert (alert-id uint))
    (map-get? temperature-alerts { alert-id: alert-id })
)

(define-read-only (get-custody-transfer (transfer-id uint))
    (map-get? custody-transfers { transfer-id: transfer-id })
)

(define-read-only (is-authorized-handler (handler principal))
    (match (map-get? authorized-handlers { handler-address: handler })
        handler-info (get is-active handler-info)
        false
    )
)

(define-read-only (get-handler-info (handler principal))
    (map-get? authorized-handlers { handler-address: handler })
)

(define-read-only (get-shipment-reading-count (shipment-id uint))
    (default-to u0
        (get count (map-get? shipment-reading-count { shipment-id: shipment-id }))
    )
)

(define-read-only (check-temperature-compliance (temperature int) (min-temp int) (max-temp int))
    (and (>= temperature min-temp) (<= temperature max-temp))
)

;; Public functions

;; Register authorized handler
(define-public (register-handler
    (handler-address principal)
    (name (string-ascii 100))
    (organization (string-ascii 100))
    (credential-type (string-ascii 50))
)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (asserts! (is-none (map-get? authorized-handlers { handler-address: handler-address })) ERR-ALREADY-EXISTS)
        (ok (map-set authorized-handlers
            { handler-address: handler-address }
            {
                name: name,
                organization: organization,
                credential-type: credential-type,
                authorized-date: block-height,
                is-active: true
            }
        ))
    )
)

;; Deactivate handler
(define-public (deactivate-handler (handler-address principal))
    (let
        (
            (handler-info (unwrap! (map-get? authorized-handlers { handler-address: handler-address }) ERR-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        (ok (map-set authorized-handlers
            { handler-address: handler-address }
            (merge handler-info { is-active: false })
        ))
    )
)

;; Create shipment
(define-public (create-shipment
    (product-name (string-ascii 100))
    (origin (string-ascii 100))
    (destination (string-ascii 100))
    (min-temp int)
    (max-temp int)
)
    (let
        (
            (new-shipment-id (+ (var-get shipment-id-nonce) u1))
        )
        (asserts! (is-authorized-handler tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (< min-temp max-temp) ERR-INVALID-TEMPERATURE)
        (map-set shipments
            { shipment-id: new-shipment-id }
            {
                product-name: product-name,
                origin: origin,
                destination: destination,
                min-temp: min-temp,
                max-temp: max-temp,
                current-handler: tx-sender,
                status: "in-transit",
                created-at: block-height,
                completed-at: none,
                is-compliant: true,
                total-violations: u0
            }
        )
        (map-set shipment-reading-count
            { shipment-id: new-shipment-id }
            { count: u0 }
        )
        (var-set shipment-id-nonce new-shipment-id)
        (ok new-shipment-id)
    )
)

;; Record temperature reading
(define-public (record-temperature
    (shipment-id uint)
    (temperature int)
    (location (string-ascii 100))
)
    (let
        (
            (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-NOT-FOUND))
            (new-reading-id (+ (var-get temperature-reading-nonce) u1))
            (is-compliant (check-temperature-compliance temperature (get min-temp shipment) (get max-temp shipment)))
            (reading-count (get-shipment-reading-count shipment-id))
        )
        (asserts! (is-authorized-handler tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status shipment) "in-transit") ERR-SHIPMENT-COMPLETED)
        
        ;; Record temperature reading
        (map-set temperature-readings
            { reading-id: new-reading-id }
            {
                shipment-id: shipment-id,
                temperature: temperature,
                location: location,
                recorded-by: tx-sender,
                recorded-at: block-height,
                is-compliant: is-compliant
            }
        )
        
        ;; Update reading count
        (map-set shipment-reading-count
            { shipment-id: shipment-id }
            { count: (+ reading-count u1) }
        )
        
        ;; Update nonce
        (var-set temperature-reading-nonce new-reading-id)
        
        ;; If temperature violation, trigger alert and update shipment
        (if (not is-compliant)
            (begin
                (try! (trigger-temperature-alert shipment-id new-reading-id temperature))
                (map-set shipments
                    { shipment-id: shipment-id }
                    (merge shipment {
                        is-compliant: false,
                        total-violations: (+ (get total-violations shipment) u1)
                    })
                )
                (ok new-reading-id)
            )
            (ok new-reading-id)
        )
    )
)

;; Trigger temperature alert (internal)
(define-private (trigger-temperature-alert (shipment-id uint) (reading-id uint) (temperature int))
    (let
        (
            (new-alert-id (+ (var-get alert-id-nonce) u1))
            (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-NOT-FOUND))
            (temp-diff-low (- temperature (get min-temp shipment)))
            (temp-diff-high (- temperature (get max-temp shipment)))
            (severity (if (or (< temp-diff-low -50) (> temp-diff-high 50)) "critical" "warning"))
        )
        (map-set temperature-alerts
            { alert-id: new-alert-id }
            {
                shipment-id: shipment-id,
                reading-id: reading-id,
                alert-type: "temperature-violation",
                severity: severity,
                triggered-at: block-height,
                acknowledged-by: none,
                acknowledged-at: none,
                resolved-by: none,
                resolved-at: none,
                resolution-notes: none,
                status: "active"
            }
        )
        (var-set alert-id-nonce new-alert-id)
        (ok new-alert-id)
    )
)

;; Acknowledge alert
(define-public (acknowledge-alert (alert-id uint))
    (let
        (
            (alert (unwrap! (map-get? temperature-alerts { alert-id: alert-id }) ERR-NOT-FOUND))
        )
        (asserts! (is-authorized-handler tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status alert) "active") ERR-INVALID-STATUS)
        (ok (map-set temperature-alerts
            { alert-id: alert-id }
            (merge alert {
                acknowledged-by: (some tx-sender),
                acknowledged-at: (some block-height),
                status: "acknowledged"
            })
        ))
    )
)

;; Resolve alert
(define-public (resolve-alert (alert-id uint) (resolution-notes (string-ascii 200)))
    (let
        (
            (alert (unwrap! (map-get? temperature-alerts { alert-id: alert-id }) ERR-NOT-FOUND))
        )
        (asserts! (is-authorized-handler tx-sender) ERR-NOT-AUTHORIZED)
        (asserts! (or (is-eq (get status alert) "active") (is-eq (get status alert) "acknowledged")) ERR-INVALID-STATUS)
        (ok (map-set temperature-alerts
            { alert-id: alert-id }
            (merge alert {
                resolved-by: (some tx-sender),
                resolved-at: (some block-height),
                resolution-notes: (some resolution-notes),
                status: "resolved"
            })
        ))
    )
)

;; Transfer custody
(define-public (transfer-custody
    (shipment-id uint)
    (to-handler principal)
    (location (string-ascii 100))
    (notes (string-ascii 200))
)
    (let
        (
            (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-NOT-FOUND))
            (new-transfer-id (+ (var-get custody-transfer-nonce) u1))
        )
        (asserts! (is-eq tx-sender (get current-handler shipment)) ERR-NOT-HANDLER)
        (asserts! (is-authorized-handler to-handler) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status shipment) "in-transit") ERR-SHIPMENT-COMPLETED)
        
        ;; Record custody transfer
        (map-set custody-transfers
            { transfer-id: new-transfer-id }
            {
                shipment-id: shipment-id,
                from-handler: tx-sender,
                to-handler: to-handler,
                location: location,
                transfer-time: block-height,
                notes: notes
            }
        )
        
        ;; Update shipment handler
        (map-set shipments
            { shipment-id: shipment-id }
            (merge shipment { current-handler: to-handler })
        )
        
        (var-set custody-transfer-nonce new-transfer-id)
        (ok new-transfer-id)
    )
)

;; Complete shipment
(define-public (complete-shipment (shipment-id uint))
    (let
        (
            (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender (get current-handler shipment)) ERR-NOT-HANDLER)
        (asserts! (is-eq (get status shipment) "in-transit") ERR-SHIPMENT-COMPLETED)
        (ok (map-set shipments
            { shipment-id: shipment-id }
            (merge shipment {
                status: "delivered",
                completed-at: (some block-height)
            })
        ))
    )
)

;; Update shipment status
(define-public (update-shipment-status (shipment-id uint) (new-status (string-ascii 20)))
    (let
        (
            (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) ERR-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender (get current-handler shipment)) ERR-NOT-HANDLER)
        (ok (map-set shipments
            { shipment-id: shipment-id }
            (merge shipment { status: new-status })
        ))
    )
)


;; title: cold-chain-monitor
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

