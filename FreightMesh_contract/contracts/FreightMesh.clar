;; FreightMesh - Shipping and Logistics Transparency Layer
;; Real-time handoff tracking across carriers, ports, and warehouses
;; Clarity 2+ compatible

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-SHIPMENT-NOT-FOUND     (err u101))
(define-constant ERR-SHIPMENT-EXISTS        (err u102))
(define-constant ERR-INVALID-STATUS        (err u103))
(define-constant ERR-INVALID-ACTOR         (err u104))
(define-constant ERR-ACTOR-EXISTS          (err u105))
(define-constant ERR-ACTOR-NOT-FOUND       (err u106))
(define-constant ERR-HANDOFF-NOT-FOUND     (err u107))
(define-constant ERR-INVALID-TRANSITION    (err u108))
(define-constant ERR-SHIPMENT-FINALIZED    (err u109))
(define-constant ERR-INVALID-WEIGHT        (err u110))
(define-constant ERR-INVALID-VALUE         (err u111))
(define-constant ERR-NOT-CUSTODIAN         (err u112))
(define-constant ERR-DISPUTE-EXISTS        (err u113))
(define-constant ERR-DISPUTE-NOT-FOUND     (err u114))
(define-constant ERR-DISPUTE-RESOLVED      (err u115))
(define-constant ERR-INVALID-CHECKPOINT    (err u116))
(define-constant ERR-BOND-TOO-LOW          (err u117))
(define-constant ERR-BOND-LOCKED           (err u118))
(define-constant ERR-EMPTY-STRING          (err u119))
(define-constant ERR-ALREADY-CONFIRMED     (err u120))

;; Shipment statuses (encoded as uint)
;; 0 = CREATED      - shipment registered, not yet picked up
;; 1 = IN-TRANSIT   - moving between nodes
;; 2 = AT-PORT      - held at a port or customs node
;; 3 = AT-WAREHOUSE - staged at a warehouse
;; 4 = OUT-FOR-DELIVERY - final mile delivery
;; 5 = DELIVERED    - confirmed received by consignee
;; 6 = EXCEPTION    - problem flagged on shipment
;; 7 = CANCELLED    - shipment voided
(define-constant STATUS-CREATED        u0)
(define-constant STATUS-IN-TRANSIT     u1)
(define-constant STATUS-AT-PORT        u2)
(define-constant STATUS-AT-WAREHOUSE   u3)
(define-constant STATUS-OUT-DELIVERY   u4)
(define-constant STATUS-DELIVERED      u5)
(define-constant STATUS-EXCEPTION      u6)
(define-constant STATUS-CANCELLED      u7)

;; Actor types (encoded as uint)
;; 0 = SHIPPER      - origin party who creates the shipment
;; 1 = CARRIER      - transport operator
;; 2 = PORT         - port authority or customs node
;; 3 = WAREHOUSE    - storage or distribution facility
;; 4 = CONSIGNEE    - final recipient of the goods
;; 5 = INSPECTOR    - regulatory or quality inspector
(define-constant ACTOR-SHIPPER    u0)
(define-constant ACTOR-CARRIER    u1)
(define-constant ACTOR-PORT       u2)
(define-constant ACTOR-WAREHOUSE  u3)
(define-constant ACTOR-CONSIGNEE  u4)
(define-constant ACTOR-INSPECTOR  u5)

;; Minimum bond in micro-STX for custody-capable actors (0.1 STX)
(define-constant MIN-CUSTODY-BOND u100000)

;; Max handoffs per shipment
(define-constant MAX-HANDOFFS u50)

;; Max checkpoints per shipment
(define-constant MAX-CHECKPOINTS u200)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Global counters
(define-data-var next-shipment-id  uint u1)
(define-data-var next-actor-id     uint u1)
(define-data-var next-handoff-id   uint u1)
(define-data-var next-dispute-id   uint u1)

;; --- Actors: carriers, ports, warehouses, shippers, consignees ---
(define-map actors
  { actor-id: uint }
  {
    principal:          principal,
    name:               (string-ascii 80),
    actor-type:         uint,
    bond-amount:        uint,       ;; micro-STX posted as performance bond
    bond-locked:        uint,       ;; portion currently locked in active custody
    active:             bool,
    registered-at:      uint,       ;; stacks-block-height at registration
    completed-handoffs: uint,
    disputed-handoffs:  uint
  }
)

;; Reverse lookup: principal -> actor-id
(define-map principal-to-actor { principal: principal } { actor-id: uint })

;; --- Shipments ---
(define-map shipments
  { shipment-id: uint }
  {
    shipper-id:           uint,
    consignee-id:         uint,
    tracking-ref:         (string-ascii 40),   ;; external reference or bill of lading
    origin:               (string-ascii 80),
    destination:          (string-ascii 80),
    description:          (string-ascii 120),
    weight-grams:         uint,               ;; weight in grams (avoids decimals)
    declared-value:       uint,               ;; micro-STX declared value of goods
    current-status:       uint,
    current-custodian-id: uint,               ;; actor-id of current holder (0 = none)
    handoff-count:        uint,
    checkpoint-count:     uint,
    created-at:           uint,               ;; stacks-block-height
    updated-at:           uint,
    finalized-at:         uint                ;; 0 until delivered or cancelled
  }
)

;; --- Handoffs: custody transfers between actors ---
(define-map handoffs
  { handoff-id: uint }
  {
    shipment-id:   uint,
    from-actor-id: uint,         ;; 0 = origin (no prior custodian)
    to-actor-id:   uint,
    from-location: (string-ascii 80),
    to-location:   (string-ascii 80),
    notes:         (string-ascii 200),
    initiated-at:  uint,         ;; stacks-block-height when from-actor signed
    confirmed-at:  uint,         ;; stacks-block-height when to-actor confirmed (0 = pending)
    status-after:  uint,         ;; shipment status that applies after this handoff
    confirmed:     bool
  }
)

;; Shipment handoff index: (shipment-id, sequence) -> handoff-id
(define-map shipment-handoff-index
  { shipment-id: uint, sequence: uint }
  { handoff-id: uint }
)

;; --- Checkpoints: lightweight location or status pings ---
(define-map checkpoints
  { shipment-id: uint, sequence: uint }
  {
    reporter-id: uint,
    location:    (string-ascii 80),
    notes:       (string-ascii 200),
    status:      uint,
    reported-at: uint           ;; stacks-block-height
  }
)

;; --- Disputes ---
(define-map disputes
  { dispute-id: uint }
  {
    shipment-id:  uint,
    handoff-id:   uint,
    filed-by-id:  uint,
    against-id:   uint,
    reason:       (string-ascii 200),
    filed-at:     uint,
    resolved-at:  uint,         ;; 0 until resolved
    resolution:   (string-ascii 200),
    resolved-by:  principal,
    ruling:       uint          ;; 0=pending, 1=filed-by wins, 2=against wins, 3=split
  }
)

;; One open dispute per handoff at a time
(define-map handoff-dispute { handoff-id: uint } { dispute-id: uint })

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (get-actor-id-for-principal (p principal))
  (match (map-get? principal-to-actor { principal: p })
    entry (some (get actor-id entry))
    none
  )
)

(define-private (actor-exists (actor-id uint))
  (is-some (map-get? actors { actor-id: actor-id }))
)

(define-private (shipment-exists (shipment-id uint))
  (is-some (map-get? shipments { shipment-id: shipment-id }))
)

;; Check whether a status transition is valid.
;; Returns true when moving from old-status to new-status is permitted.
(define-private (valid-transition (old-status uint) (new-status uint))
  (if (is-eq old-status STATUS-CREATED)
    (or (is-eq new-status STATUS-IN-TRANSIT)
        (is-eq new-status STATUS-CANCELLED))
    (if (is-eq old-status STATUS-IN-TRANSIT)
      (or (is-eq new-status STATUS-AT-PORT)
          (is-eq new-status STATUS-AT-WAREHOUSE)
          (is-eq new-status STATUS-OUT-DELIVERY)
          (is-eq new-status STATUS-EXCEPTION)
          (is-eq new-status STATUS-DELIVERED))
      (if (is-eq old-status STATUS-AT-PORT)
        (or (is-eq new-status STATUS-IN-TRANSIT)
            (is-eq new-status STATUS-EXCEPTION)
            (is-eq new-status STATUS-CANCELLED))
        (if (is-eq old-status STATUS-AT-WAREHOUSE)
          (or (is-eq new-status STATUS-IN-TRANSIT)
              (is-eq new-status STATUS-OUT-DELIVERY)
              (is-eq new-status STATUS-EXCEPTION)
              (is-eq new-status STATUS-CANCELLED))
          (if (is-eq old-status STATUS-OUT-DELIVERY)
            (or (is-eq new-status STATUS-DELIVERED)
                (is-eq new-status STATUS-EXCEPTION))
            (if (is-eq old-status STATUS-EXCEPTION)
              (or (is-eq new-status STATUS-IN-TRANSIT)
                  (is-eq new-status STATUS-CANCELLED)
                  (is-eq new-status STATUS-AT-WAREHOUSE))
              false  ;; DELIVERED and CANCELLED are terminal states
            )
          )
        )
      )
    )
  )
)

;; ============================================================
;; ACTOR MANAGEMENT
;; ============================================================

;; Register a new actor in the FreightMesh network.
;; Custody-capable actors (carrier/port/warehouse) must post a performance bond.
(define-public (register-actor
    (name       (string-ascii 80))
    (actor-type uint)
    (bond-ustx  uint))
  (let (
    (actor-id (var-get next-actor-id))
  )
    ;; Validate actor type (0-5)
    (asserts! (<= actor-type u5) ERR-INVALID-ACTOR)
    ;; Name must be non-empty
    (asserts! (> (len name) u0) ERR-EMPTY-STRING)
    ;; Principal must not already be registered
    (asserts! (is-none (map-get? principal-to-actor { principal: tx-sender }))
              ERR-ACTOR-EXISTS)
    ;; Custody-capable actors must post at least the minimum bond
    (if (or (is-eq actor-type ACTOR-CARRIER)
            (is-eq actor-type ACTOR-PORT)
            (is-eq actor-type ACTOR-WAREHOUSE))
      (begin
        (asserts! (>= bond-ustx MIN-CUSTODY-BOND) ERR-BOND-TOO-LOW)
        (try! (stx-transfer? bond-ustx tx-sender (as-contract tx-sender)))
      )
      (asserts! (is-eq bond-ustx u0) ERR-INVALID-VALUE)
    )
    (map-set actors { actor-id: actor-id }
      {
        principal:          tx-sender,
        name:               name,
        actor-type:         actor-type,
        bond-amount:        bond-ustx,
        bond-locked:        u0,
        active:             true,
        registered-at:      stacks-block-height,
        completed-handoffs: u0,
        disputed-handoffs:  u0
      }
    )
    (map-set principal-to-actor { principal: tx-sender } { actor-id: actor-id })
    (var-set next-actor-id (+ actor-id u1))
    (ok actor-id)
  )
)

;; Top up the bond for an existing custody-capable actor
(define-public (top-up-bond (additional-ustx uint))
  (let (
    (actor-id (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (actor    (unwrap! (map-get? actors { actor-id: actor-id }) ERR-ACTOR-NOT-FOUND))
  )
    (asserts! (> additional-ustx u0) ERR-INVALID-VALUE)
    (asserts! (or (is-eq (get actor-type actor) ACTOR-CARRIER)
                  (is-eq (get actor-type actor) ACTOR-PORT)
                  (is-eq (get actor-type actor) ACTOR-WAREHOUSE))
              ERR-NOT-AUTHORIZED)
    (try! (stx-transfer? additional-ustx tx-sender (as-contract tx-sender)))
    (map-set actors { actor-id: actor-id }
      (merge actor { bond-amount: (+ (get bond-amount actor) additional-ustx) })
    )
    (ok true)
  )
)

;; Withdraw unlocked bond when retiring or reducing stake above the minimum
(define-public (withdraw-bond (amount-ustx uint))
  (let (
    (actor-id  (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (actor     (unwrap! (map-get? actors { actor-id: actor-id }) ERR-ACTOR-NOT-FOUND))
    (available (- (get bond-amount actor) (get bond-locked actor)))
  )
    (asserts! (> amount-ustx u0) ERR-INVALID-VALUE)
    (asserts! (<= amount-ustx available) ERR-BOND-LOCKED)
    ;; After withdrawal, remaining bond must cover the minimum or be fully withdrawn
    (asserts!
      (or (is-eq (- available amount-ustx) u0)
          (>= (- available amount-ustx) MIN-CUSTODY-BOND))
      ERR-BOND-TOO-LOW)
    (try! (as-contract (stx-transfer? amount-ustx tx-sender (get principal actor))))
    (map-set actors { actor-id: actor-id }
      (merge actor { bond-amount: (- (get bond-amount actor) amount-ustx) })
    )
    (ok true)
  )
)

;; Voluntarily deactivate own actor record (no locked bond allowed)
(define-public (deactivate-actor)
  (let (
    (actor-id (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (actor    (unwrap! (map-get? actors { actor-id: actor-id }) ERR-ACTOR-NOT-FOUND))
  )
    (asserts! (is-eq (get bond-locked actor) u0) ERR-BOND-LOCKED)
    (map-set actors { actor-id: actor-id } (merge actor { active: false }))
    (ok true)
  )
)

;; ============================================================
;; SHIPMENT LIFECYCLE
;; ============================================================

;; Create a new shipment record.
;; Caller must be a registered and active SHIPPER or CARRIER.
(define-public (create-shipment
    (tracking-ref   (string-ascii 40))
    (origin         (string-ascii 80))
    (destination    (string-ascii 80))
    (description    (string-ascii 120))
    (weight-grams   uint)
    (declared-value uint)
    (consignee-id   uint))
  (let (
    (shipment-id (var-get next-shipment-id))
    (shipper-id  (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (shipper     (unwrap! (map-get? actors { actor-id: shipper-id }) ERR-ACTOR-NOT-FOUND))
  )
    ;; Caller must be active
    (asserts! (get active shipper) ERR-NOT-AUTHORIZED)
    ;; Caller must be a shipper or carrier
    (asserts! (or (is-eq (get actor-type shipper) ACTOR-SHIPPER)
                  (is-eq (get actor-type shipper) ACTOR-CARRIER))
              ERR-NOT-AUTHORIZED)
    ;; Consignee must exist
    (asserts! (actor-exists consignee-id) ERR-ACTOR-NOT-FOUND)
    ;; Validate non-empty strings and positive weight
    (asserts! (> (len tracking-ref) u0) ERR-EMPTY-STRING)
    (asserts! (> (len origin) u0)       ERR-EMPTY-STRING)
    (asserts! (> (len destination) u0)  ERR-EMPTY-STRING)
    (asserts! (> weight-grams u0)       ERR-INVALID-WEIGHT)
    (map-set shipments { shipment-id: shipment-id }
      {
        shipper-id:           shipper-id,
        consignee-id:         consignee-id,
        tracking-ref:         tracking-ref,
        origin:               origin,
        destination:          destination,
        description:          description,
        weight-grams:         weight-grams,
        declared-value:       declared-value,
        current-status:       STATUS-CREATED,
        current-custodian-id: shipper-id,
        handoff-count:        u0,
        checkpoint-count:     u0,
        created-at:           stacks-block-height,
        updated-at:           stacks-block-height,
        finalized-at:         u0
      }
    )
    (var-set next-shipment-id (+ shipment-id u1))
    (ok shipment-id)
  )
)

;; ============================================================
;; HANDOFF MANAGEMENT
;; ============================================================

;; Initiate a custody handoff.
;; The current custodian passes the baton to another actor.
;; This creates the handoff record in "pending confirmation" state.
;; Status updates immediately; custodian transfers only after confirmation.
(define-public (initiate-handoff
    (shipment-id   uint)
    (to-actor-id   uint)
    (from-location (string-ascii 80))
    (to-location   (string-ascii 80))
    (notes         (string-ascii 200))
    (new-status    uint))
  (let (
    (shipment   (unwrap! (map-get? shipments { shipment-id: shipment-id })
                         ERR-SHIPMENT-NOT-FOUND))
    (from-id    (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (handoff-id (var-get next-handoff-id))
    (seq        (get handoff-count shipment))
  )
    ;; Shipment must not be finalized
    (asserts! (is-eq (get finalized-at shipment) u0) ERR-SHIPMENT-FINALIZED)
    ;; Caller must be the current custodian
    (asserts! (is-eq from-id (get current-custodian-id shipment)) ERR-NOT-CUSTODIAN)
    ;; Cap total handoffs per shipment
    (asserts! (< seq MAX-HANDOFFS) ERR-INVALID-TRANSITION)
    (let ((to-actor (unwrap! (map-get? actors { actor-id: to-actor-id }) ERR-ACTOR-NOT-FOUND)))
      ;; Destination actor must be active
      (asserts! (get active to-actor) ERR-INVALID-ACTOR)
      ;; Status transition must be permitted
      (asserts! (valid-transition (get current-status shipment) new-status)
                ERR-INVALID-TRANSITION)
      (map-set handoffs { handoff-id: handoff-id }
        {
          shipment-id:   shipment-id,
          from-actor-id: from-id,
          to-actor-id:   to-actor-id,
          from-location: from-location,
          to-location:   to-location,
          notes:         notes,
          initiated-at:  stacks-block-height,
          confirmed-at:  u0,
          status-after:  new-status,
          confirmed:     false
        }
      )
      (map-set shipment-handoff-index
        { shipment-id: shipment-id, sequence: seq }
        { handoff-id: handoff-id }
      )
      ;; Status advances immediately; custody transfers on confirmation
      (map-set shipments { shipment-id: shipment-id }
        (merge shipment {
          current-status: new-status,
          handoff-count:  (+ seq u1),
          updated-at:     stacks-block-height
        })
      )
      (var-set next-handoff-id (+ handoff-id u1))
      (ok handoff-id)
    )
  )
)

;; Confirm receipt of a handoff.
;; The to-actor acknowledges taking physical custody of the shipment.
(define-public (confirm-handoff (handoff-id uint))
  (let (
    (handoff   (unwrap! (map-get? handoffs { handoff-id: handoff-id }) ERR-HANDOFF-NOT-FOUND))
    (caller-id (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (shipment  (unwrap! (map-get? shipments { shipment-id: (get shipment-id handoff) })
                        ERR-SHIPMENT-NOT-FOUND))
  )
    ;; Only the designated recipient may confirm
    (asserts! (is-eq caller-id (get to-actor-id handoff)) ERR-NOT-AUTHORIZED)
    ;; Must not already be confirmed
    (asserts! (not (get confirmed handoff)) ERR-ALREADY-CONFIRMED)
    ;; Shipment must not be finalized
    (asserts! (is-eq (get finalized-at shipment) u0) ERR-SHIPMENT-FINALIZED)
    ;; Determine whether this handoff finalizes the shipment
    (let (
      (is-final (or (is-eq (get status-after handoff) STATUS-DELIVERED)
                    (is-eq (get status-after handoff) STATUS-CANCELLED)))
    )
      (map-set handoffs { handoff-id: handoff-id }
        (merge handoff {
          confirmed:    true,
          confirmed-at: stacks-block-height
        })
      )
      (map-set shipments { shipment-id: (get shipment-id handoff) }
        (merge shipment {
          current-custodian-id: caller-id,
          updated-at:           stacks-block-height,
          finalized-at:         (if is-final stacks-block-height u0)
        })
      )
      ;; Credit completed-handoffs stat for the releasing actor
      (match (map-get? actors { actor-id: (get from-actor-id handoff) })
        from-actor
          (map-set actors { actor-id: (get from-actor-id handoff) }
            (merge from-actor {
              completed-handoffs: (+ (get completed-handoffs from-actor) u1)
            })
          )
        true
      )
      (ok true)
    )
  )
)

;; ============================================================
;; CHECKPOINTS
;; ============================================================

;; Record a lightweight location or status update on a shipment.
;; The current custodian or any registered inspector may add checkpoints.
(define-public (add-checkpoint
    (shipment-id uint)
    (location    (string-ascii 80))
    (notes       (string-ascii 200))
    (status      uint))
  (let (
    (shipment    (unwrap! (map-get? shipments { shipment-id: shipment-id })
                          ERR-SHIPMENT-NOT-FOUND))
    (reporter-id (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (reporter    (unwrap! (map-get? actors { actor-id: reporter-id }) ERR-ACTOR-NOT-FOUND))
    (seq         (get checkpoint-count shipment))
  )
    ;; Reporter must be active
    (asserts! (get active reporter) ERR-NOT-AUTHORIZED)
    ;; Reporter must be current custodian or an inspector
    (asserts! (or (is-eq reporter-id (get current-custodian-id shipment))
                  (is-eq (get actor-type reporter) ACTOR-INSPECTOR))
              ERR-NOT-AUTHORIZED)
    ;; Shipment must not be finalized
    (asserts! (is-eq (get finalized-at shipment) u0) ERR-SHIPMENT-FINALIZED)
    ;; Status value must be in range
    (asserts! (<= status STATUS-CANCELLED) ERR-INVALID-STATUS)
    ;; Cap checkpoints per shipment
    (asserts! (< seq MAX-CHECKPOINTS) ERR-INVALID-CHECKPOINT)
    (map-set checkpoints { shipment-id: shipment-id, sequence: seq }
      {
        reporter-id: reporter-id,
        location:    location,
        notes:       notes,
        status:      status,
        reported-at: stacks-block-height
      }
    )
    (map-set shipments { shipment-id: shipment-id }
      (merge shipment {
        checkpoint-count: (+ seq u1),
        updated-at:       stacks-block-height
      })
    )
    (ok seq)
  )
)

;; ============================================================
;; DISPUTE RESOLUTION
;; ============================================================

;; File a dispute against the actor responsible for a given handoff.
;; Eligible filers: shipper, consignee, or either actor involved in the handoff.
(define-public (file-dispute
    (handoff-id uint)
    (reason     (string-ascii 200)))
  (let (
    (handoff    (unwrap! (map-get? handoffs { handoff-id: handoff-id }) ERR-HANDOFF-NOT-FOUND))
    (shipment   (unwrap! (map-get? shipments { shipment-id: (get shipment-id handoff) })
                         ERR-SHIPMENT-NOT-FOUND))
    (caller-id  (unwrap! (get-actor-id-for-principal tx-sender) ERR-ACTOR-NOT-FOUND))
    (dispute-id (var-get next-dispute-id))
  )
    ;; No duplicate open dispute on the same handoff
    (asserts! (is-none (map-get? handoff-dispute { handoff-id: handoff-id })) ERR-DISPUTE-EXISTS)
    ;; Only parties associated with the shipment or handoff may file
    (asserts! (or (is-eq caller-id (get shipper-id shipment))
                  (is-eq caller-id (get consignee-id shipment))
                  (is-eq caller-id (get from-actor-id handoff))
                  (is-eq caller-id (get to-actor-id handoff)))
              ERR-NOT-AUTHORIZED)
    (asserts! (> (len reason) u0) ERR-EMPTY-STRING)
    ;; The "against" party is from-actor if handoff unconfirmed, to-actor if already confirmed
    (let ((against-id (if (get confirmed handoff)
                        (get to-actor-id handoff)
                        (get from-actor-id handoff))))
      (map-set disputes { dispute-id: dispute-id }
        {
          shipment-id:  (get shipment-id handoff),
          handoff-id:   handoff-id,
          filed-by-id:  caller-id,
          against-id:   against-id,
          reason:       reason,
          filed-at:     stacks-block-height,
          resolved-at:  u0,
          resolution:   "",
          resolved-by:  CONTRACT-OWNER,
          ruling:       u0
        }
      )
      (map-set handoff-dispute { handoff-id: handoff-id } { dispute-id: dispute-id })
      ;; Increment disputed-handoffs counter on the accused actor
      (match (map-get? actors { actor-id: against-id })
        accused
          (map-set actors { actor-id: against-id }
            (merge accused { disputed-handoffs: (+ (get disputed-handoffs accused) u1) }))
        true
      )
      (var-set next-dispute-id (+ dispute-id u1))
      (ok dispute-id)
    )
  )
)

;; Resolve a dispute. Contract owner acts as arbitrator.
;; ruling:
;;   1 = filed-by wins  (10% bond slashed from against-actor, paid to winner)
;;   2 = against wins   (frivolous dispute, no bond action)
;;   3 = split          (no fault, no bond action)
(define-public (resolve-dispute
    (dispute-id uint)
    (ruling     uint)
    (resolution (string-ascii 200)))
  (let (
    (dispute (unwrap! (map-get? disputes { dispute-id: dispute-id }) ERR-DISPUTE-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get resolved-at dispute) u0) ERR-DISPUTE-RESOLVED)
    (asserts! (and (>= ruling u1) (<= ruling u3)) ERR-INVALID-VALUE)
    (asserts! (> (len resolution) u0) ERR-EMPTY-STRING)
    ;; Slash 10% of the accused actor's bond if the filer wins
    (if (is-eq ruling u1)
      (match (map-get? actors { actor-id: (get against-id dispute) })
        accused
          (let ((slash-amount (/ (get bond-amount accused) u10)))
            (match (map-get? actors { actor-id: (get filed-by-id dispute) })
              winner
                (if (> slash-amount u0)
                  (begin
                    (try! (as-contract (stx-transfer? slash-amount
                            tx-sender
                            (get principal winner))))
                    (map-set actors { actor-id: (get against-id dispute) }
                      (merge accused {
                        bond-amount: (- (get bond-amount accused) slash-amount)
                      })
                    )
                  )
                  true
                )
              true
            )
          )
        true
      )
      true
    )
    (map-set disputes { dispute-id: dispute-id }
      (merge dispute {
        resolved-at: stacks-block-height,
        resolution:  resolution,
        resolved-by: tx-sender,
        ruling:      ruling
      })
    )
    (ok true)
  )
)

;; ============================================================
;; ADMIN / GOVERNANCE
;; ============================================================

;; Contract owner can suspend a malicious or non-compliant actor
(define-public (suspend-actor (actor-id uint))
  (let (
    (actor (unwrap! (map-get? actors { actor-id: actor-id }) ERR-ACTOR-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set actors { actor-id: actor-id } (merge actor { active: false }))
    (ok true)
  )
)

;; Contract owner can reactivate a previously suspended actor
(define-public (reactivate-actor (actor-id uint))
  (let (
    (actor (unwrap! (map-get? actors { actor-id: actor-id }) ERR-ACTOR-NOT-FOUND))
  )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set actors { actor-id: actor-id } (merge actor { active: true }))
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-shipment (shipment-id uint))
  (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-actor (actor-id uint))
  (map-get? actors { actor-id: actor-id })
)

(define-read-only (get-actor-by-principal (p principal))
  (match (map-get? principal-to-actor { principal: p })
    entry (map-get? actors { actor-id: (get actor-id entry) })
    none
  )
)

(define-read-only (get-handoff (handoff-id uint))
  (map-get? handoffs { handoff-id: handoff-id })
)

(define-read-only (get-shipment-handoff (shipment-id uint) (sequence uint))
  (match (map-get? shipment-handoff-index
            { shipment-id: shipment-id, sequence: sequence })
    entry (map-get? handoffs { handoff-id: (get handoff-id entry) })
    none
  )
)

(define-read-only (get-checkpoint (shipment-id uint) (sequence uint))
  (map-get? checkpoints { shipment-id: shipment-id, sequence: sequence })
)

(define-read-only (get-dispute (dispute-id uint))
  (map-get? disputes { dispute-id: dispute-id })
)

(define-read-only (get-handoff-dispute (handoff-id uint))
  (match (map-get? handoff-dispute { handoff-id: handoff-id })
    entry (map-get? disputes { dispute-id: (get dispute-id entry) })
    none
  )
)

;; Returns current counters for off-chain indexers
(define-read-only (get-next-ids)
  {
    next-shipment-id: (var-get next-shipment-id),
    next-actor-id:    (var-get next-actor-id),
    next-handoff-id:  (var-get next-handoff-id),
    next-dispute-id:  (var-get next-dispute-id)
  }
)

;; Quick-read for shipment status and logistics counters
(define-read-only (get-shipment-status (shipment-id uint))
  (match (map-get? shipments { shipment-id: shipment-id })
    s (some {
        status:           (get current-status s),
        custodian-id:     (get current-custodian-id s),
        handoff-count:    (get handoff-count s),
        checkpoint-count: (get checkpoint-count s),
        finalized-at:     (get finalized-at s),
        updated-at:       (get updated-at s)
      })
    none
  )
)

;; Public reputation summary for any actor
(define-read-only (get-actor-reputation (actor-id uint))
  (match (map-get? actors { actor-id: actor-id })
    a (some {
        name:               (get name a),
        actor-type:         (get actor-type a),
        active:             (get active a),
        bond-available:     (- (get bond-amount a) (get bond-locked a)),
        completed-handoffs: (get completed-handoffs a),
        disputed-handoffs:  (get disputed-handoffs a)
      })
    none
  )
)

;; Check if a specific handoff has been confirmed by the recipient
(define-read-only (is-handoff-confirmed (handoff-id uint))
  (match (map-get? handoffs { handoff-id: handoff-id })
    h (some (get confirmed h))
    none
  )
)

;; Retrieve origin, destination, and tracking reference for a shipment
(define-read-only (get-shipment-route (shipment-id uint))
  (match (map-get? shipments { shipment-id: shipment-id })
    s (some {
        origin:       (get origin s),
        destination:  (get destination s),
        tracking-ref: (get tracking-ref s),
        created-at:   (get created-at s)
      })
    none
  )
)
