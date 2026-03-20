# FreightMesh

A shipping and logistics transparency layer built on the Stacks blockchain. FreightMesh provides immutable, real-time handoff tracking across carriers, ports, and warehouses using Clarity smart contracts.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Actor Types](#actor-types)
  - [Shipment Statuses](#shipment-statuses)
  - [Status Transition Rules](#status-transition-rules)
- [Contract Functions](#contract-functions)
  - [Actor Management](#actor-management)
  - [Shipment Lifecycle](#shipment-lifecycle)
  - [Handoff Management](#handoff-management)
  - [Checkpoints](#checkpoints)
  - [Dispute Resolution](#dispute-resolution)
  - [Admin / Governance](#admin--governance)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

FreightMesh is a Clarity 2+ smart contract deployed on the Stacks blockchain that creates a shared, tamper-proof record of custody for physical shipments. Every time a parcel, container, or pallet changes hands — from shipper to carrier, carrier to port, port to warehouse, or warehouse to consignee — FreightMesh records the transfer on-chain.

Actors in the network post STX performance bonds that are held in escrow and subject to slashing if a dispute is ruled against them. This cryptoeconomic incentive aligns the behavior of all parties with truthful, timely reporting.

---

## Features

- **Registered actor network** — Shippers, carriers, ports, warehouses, consignees, and inspectors are each assigned a unique on-chain identity with reputation metrics.
- **Performance bonds** — Custody-capable actors (carriers, ports, warehouses) must post a minimum STX bond before participating. Bonds are held in contract escrow and partially slashed on adverse dispute rulings.
- **Shipment creation** — Shippers and carriers create shipment records with tracking references, declared values, weights, origins, and destinations.
- **Two-step handoff protocol** — Custody transfers are initiated by the releasing party and confirmed by the receiving party, providing mutual acknowledgment at every node.
- **Enforced status transitions** — A deterministic state machine governs which status changes are legal, preventing invalid or retroactive status updates.
- **Lightweight checkpoints** — Custodians and inspectors can log GPS pings, temperature readings, or status notes without triggering a full custody transfer.
- **Dispute filing and arbitration** — Any party associated with a shipment or handoff may open a dispute. The contract owner acts as arbitrator and can slash 10 % of the accused actor's bond if the filer wins.
- **Actor reputation** — Each actor accumulates an on-chain record of completed handoffs and disputed handoffs, visible to counterparties before they agree to do business.
- **Admin controls** — The contract owner can suspend non-compliant actors and reactivate them after remediation.

---

## Architecture

### Actor Types

| Code | Constant | Description |
|------|----------|-------------|
| 0 | ACTOR-SHIPPER | Origin party who creates the shipment |
| 1 | ACTOR-CARRIER | Transport operator moving the shipment |
| 2 | ACTOR-PORT | Port authority or customs node |
| 3 | ACTOR-WAREHOUSE | Storage or distribution facility |
| 4 | ACTOR-CONSIGNEE | Final recipient of the goods |
| 5 | ACTOR-INSPECTOR | Regulatory or quality inspector |

Actors with types 1, 2, and 3 (carrier, port, warehouse) must post a minimum bond of **0.1 STX (100,000 micro-STX)** at registration.

### Shipment Statuses

| Code | Constant | Meaning |
|------|----------|---------|
| 0 | STATUS-CREATED | Shipment registered, not yet picked up |
| 1 | STATUS-IN-TRANSIT | Moving between logistics nodes |
| 2 | STATUS-AT-PORT | Held at a port or customs node |
| 3 | STATUS-AT-WAREHOUSE | Staged at a warehouse |
| 4 | STATUS-OUT-DELIVERY | Final-mile delivery in progress |
| 5 | STATUS-DELIVERED | Confirmed received by consignee — terminal |
| 6 | STATUS-EXCEPTION | Problem flagged on the shipment |
| 7 | STATUS-CANCELLED | Shipment voided — terminal |

### Status Transition Rules

Only the following transitions are permitted by the contract:

```
CREATED        -> IN-TRANSIT | CANCELLED
IN-TRANSIT     -> AT-PORT | AT-WAREHOUSE | OUT-DELIVERY | EXCEPTION | DELIVERED
AT-PORT        -> IN-TRANSIT | EXCEPTION | CANCELLED
AT-WAREHOUSE   -> IN-TRANSIT | OUT-DELIVERY | EXCEPTION | CANCELLED
OUT-DELIVERY   -> DELIVERED | EXCEPTION
EXCEPTION      -> IN-TRANSIT | AT-WAREHOUSE | CANCELLED
DELIVERED      (terminal — no further transitions)
CANCELLED      (terminal — no further transitions)
```

---

## Contract Functions

### Actor Management

#### `register-actor`

Registers the calling principal as a new actor in the FreightMesh network.

| Parameter | Type | Description |
|-----------|------|-------------|
| `name` | `(string-ascii 80)` | Human-readable display name for the actor |
| `actor-type` | `uint` | Actor type code (0–5, see Actor Types table) |
| `bond-ustx` | `uint` | Bond amount in micro-STX; must be 0 for non-custody types, >= 100,000 for custody types |

Returns `(ok uint)` containing the new actor ID, or an error code.

Rules:
- Each principal may only be registered once.
- Carriers, ports, and warehouses must transfer at least MIN-CUSTODY-BOND micro-STX to the contract.
- Shippers, consignees, and inspectors must pass `bond-ustx = 0`.

---

#### `top-up-bond`

Increases the bond balance for an already-registered custody-capable actor.

| Parameter | Type | Description |
|-----------|------|-------------|
| `additional-ustx` | `uint` | Amount of micro-STX to add to the existing bond |

Returns `(ok true)` on success.

---

#### `withdraw-bond`

Withdraws a portion of the unlocked bond back to the actor's principal.

| Parameter | Type | Description |
|-----------|------|-------------|
| `amount-ustx` | `uint` | Amount of micro-STX to withdraw |

Rules:
- The actor may not withdraw locked bond (bond held against active custody).
- After withdrawal the remaining bond must either be zero or at or above MIN-CUSTODY-BOND.

Returns `(ok true)` on success.

---

#### `deactivate-actor`

Voluntarily deactivates the calling actor's record. The actor must have no locked bond.

Takes no parameters. Returns `(ok true)` on success.

---

### Shipment Lifecycle

#### `create-shipment`

Creates a new shipment record. The caller becomes the initial shipper and first custodian.

| Parameter | Type | Description |
|-----------|------|-------------|
| `tracking-ref` | `(string-ascii 40)` | External reference number or bill-of-lading identifier |
| `origin` | `(string-ascii 80)` | Origin location name or address |
| `destination` | `(string-ascii 80)` | Destination location name or address |
| `description` | `(string-ascii 120)` | Brief description of the goods |
| `weight-grams` | `uint` | Shipment weight in grams (must be > 0) |
| `declared-value` | `uint` | Declared value of goods in micro-STX |
| `consignee-id` | `uint` | Actor ID of the intended final recipient |

Returns `(ok uint)` containing the new shipment ID.

Rules:
- Caller must be a registered, active shipper or carrier.
- `consignee-id` must reference an existing actor.
- `tracking-ref`, `origin`, and `destination` must all be non-empty strings.

---

### Handoff Management

#### `initiate-handoff`

Initiates a custody transfer from the current custodian to another actor. The shipment status advances immediately; physical custody transfers only after the recipient confirms.

| Parameter | Type | Description |
|-----------|------|-------------|
| `shipment-id` | `uint` | ID of the shipment being handed off |
| `to-actor-id` | `uint` | Actor ID of the intended new custodian |
| `from-location` | `(string-ascii 80)` | Location where handoff originates |
| `to-location` | `(string-ascii 80)` | Location where the receiving actor will take custody |
| `notes` | `(string-ascii 200)` | Optional free-text notes about the handoff |
| `new-status` | `uint` | Desired shipment status after this handoff |

Returns `(ok uint)` containing the new handoff ID.

Rules:
- Caller must be the current custodian of the shipment.
- The shipment must not be finalized (delivered or cancelled).
- The receiving actor must be active.
- `new-status` must represent a valid transition from the current status.
- A maximum of 50 handoffs per shipment is enforced.

---

#### `confirm-handoff`

Confirms receipt of a pending handoff. The receiving actor acknowledges taking physical custody.

| Parameter | Type | Description |
|-----------|------|-------------|
| `handoff-id` | `uint` | ID of the handoff to confirm |

Returns `(ok true)` on success.

Rules:
- Only the designated `to-actor` of the handoff may call this function.
- The handoff must not already be confirmed.
- The shipment must not be finalized.
- If the resulting status is DELIVERED or CANCELLED the shipment is marked as finalized at the current block height.
- The releasing actor's `completed-handoffs` counter is incremented.

---

### Checkpoints

#### `add-checkpoint`

Records a lightweight location ping or status update on a shipment without transferring custody.

| Parameter | Type | Description |
|-----------|------|-------------|
| `shipment-id` | `uint` | ID of the shipment to annotate |
| `location` | `(string-ascii 80)` | Current reported location |
| `notes` | `(string-ascii 200)` | Optional free-text notes |
| `status` | `uint` | Status code to record with this checkpoint |

Returns `(ok uint)` containing the checkpoint sequence number.

Rules:
- Caller must be the current custodian or a registered inspector.
- The shipment must not be finalized.
- `status` must be a valid status code (0–7).
- A maximum of 200 checkpoints per shipment is enforced.

---

### Dispute Resolution

#### `file-dispute`

Opens a dispute against the party responsible for a given handoff.

| Parameter | Type | Description |
|-----------|------|-------------|
| `handoff-id` | `uint` | ID of the handoff being disputed |
| `reason` | `(string-ascii 200)` | Description of the issue |

Returns `(ok uint)` containing the new dispute ID.

Rules:
- Only the shipper, consignee, or either actor directly involved in the handoff may file.
- Only one open dispute per handoff is allowed at a time.
- `reason` must be a non-empty string.
- If the handoff is unconfirmed, the dispute is filed against the `from-actor`; if already confirmed, against the `to-actor`.
- The accused actor's `disputed-handoffs` counter is incremented.

---

#### `resolve-dispute`

Resolves an open dispute. Only the contract owner may call this function.

| Parameter | Type | Description |
|-----------|------|-------------|
| `dispute-id` | `uint` | ID of the dispute to resolve |
| `ruling` | `uint` | Resolution ruling: `1` = filer wins, `2` = accused wins, `3` = split/no fault |
| `resolution` | `(string-ascii 200)` | Written explanation of the ruling |

Returns `(ok true)` on success.

Ruling behavior:
- **Ruling 1 (filer wins):** 10 % of the accused actor's total bond is transferred directly to the filer's principal address and deducted from the accused's bond balance.
- **Ruling 2 (accused wins):** No bond action. The dispute is marked resolved.
- **Ruling 3 (split):** No bond action. The dispute is marked resolved.

---

### Admin / Governance

#### `suspend-actor`

Immediately deactivates an actor, preventing them from participating in new handoffs or checkpoints. Only the contract owner may call this function.

| Parameter | Type | Description |
|-----------|------|-------------|
| `actor-id` | `uint` | ID of the actor to suspend |

Returns `(ok true)` on success.

---

#### `reactivate-actor`

Reactivates a previously suspended actor. Only the contract owner may call this function.

| Parameter | Type | Description |
|-----------|------|-------------|
| `actor-id` | `uint` | ID of the actor to reactivate |

Returns `(ok true)` on success.

---

### Read-Only Functions

All read-only functions can be called by any principal at no cost and do not modify state.

| Function | Parameters | Returns |
|----------|------------|---------|
| `get-shipment` | `shipment-id: uint` | Full shipment record or `none` |
| `get-actor` | `actor-id: uint` | Full actor record or `none` |
| `get-actor-by-principal` | `p: principal` | Full actor record for the given principal or `none` |
| `get-handoff` | `handoff-id: uint` | Full handoff record or `none` |
| `get-shipment-handoff` | `shipment-id: uint`, `sequence: uint` | Handoff at a given sequence index or `none` |
| `get-checkpoint` | `shipment-id: uint`, `sequence: uint` | Checkpoint at a given sequence index or `none` |
| `get-dispute` | `dispute-id: uint` | Full dispute record or `none` |
| `get-handoff-dispute` | `handoff-id: uint` | Open dispute for the given handoff or `none` |
| `get-next-ids` | — | Map of all current auto-increment counters |
| `get-shipment-status` | `shipment-id: uint` | Condensed status summary or `none` |
| `get-actor-reputation` | `actor-id: uint` | Reputation summary with bond and handoff stats or `none` |
| `is-handoff-confirmed` | `handoff-id: uint` | `(some bool)` confirmation status or `none` |
| `get-shipment-route` | `shipment-id: uint` | Origin, destination, tracking reference, and creation block or `none` |

---

## Error Codes

| Code | Constant | Cause |
|------|----------|-------|
| u100 | ERR-NOT-AUTHORIZED | Caller lacks permission for the operation |
| u101 | ERR-SHIPMENT-NOT-FOUND | No shipment exists with the given ID |
| u102 | ERR-SHIPMENT-EXISTS | (Reserved) |
| u103 | ERR-INVALID-STATUS | Status value is out of range |
| u104 | ERR-INVALID-ACTOR | Actor type is out of range or actor is inactive |
| u105 | ERR-ACTOR-EXISTS | Principal is already registered as an actor |
| u106 | ERR-ACTOR-NOT-FOUND | No actor is registered for this principal or ID |
| u107 | ERR-HANDOFF-NOT-FOUND | No handoff exists with the given ID |
| u108 | ERR-INVALID-TRANSITION | The requested status transition is not permitted, or handoff cap reached |
| u109 | ERR-SHIPMENT-FINALIZED | Shipment has already been delivered or cancelled |
| u110 | ERR-INVALID-WEIGHT | Weight must be greater than zero |
| u111 | ERR-INVALID-VALUE | Numeric argument is zero or out of acceptable range |
| u112 | ERR-NOT-CUSTODIAN | Caller is not the current custodian of the shipment |
| u113 | ERR-DISPUTE-EXISTS | An open dispute already exists for this handoff |
| u114 | ERR-DISPUTE-NOT-FOUND | No dispute exists with the given ID |
| u115 | ERR-DISPUTE-RESOLVED | Dispute has already been resolved |
| u116 | ERR-INVALID-CHECKPOINT | Checkpoint cap of 200 per shipment has been reached |
| u117 | ERR-BOND-TOO-LOW | Bond amount is below the minimum required (100,000 micro-STX) |
| u118 | ERR-BOND-LOCKED | Bond is partially or fully locked and cannot be withdrawn |
| u119 | ERR-EMPTY-STRING | A required string parameter was empty |
| u120 | ERR-ALREADY-CONFIRMED | Handoff has already been confirmed by the recipient |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for test tooling)
- [Git](https://git-scm.com/)

### Clone and Initialize

```bash
git clone https://github.com/your-org/freightmesh.git
cd freightmesh
clarinet check
```

### Project Structure

```
freightmesh/
├── contracts/
│   └── freightmesh.clar
├── tests/
│   └── freightmesh.test.ts
├── settings/
│   ├── Devnet.toml
│   ├── Testnet.toml
│   └── Mainnet.toml
└── Clarinet.toml
```

### Clarinet.toml

Ensure your `Clarinet.toml` references the contract:

```toml
[project]
name = "freightmesh"
requirements = []

[contracts.freightmesh]
path = "contracts/freightmesh.clar"
clarity_version = 2
epoch = "2.5"
```

---

## Testing

Run the full test suite using Clarinet's integrated test runner:

```bash
clarinet test
```

Run a specific test file:

```bash
clarinet test tests/freightmesh.test.ts
```

Launch an interactive REPL to manually invoke contract functions against a simulated chain:

```bash
clarinet console
```

Example REPL session:

```clarinet
;; Register a carrier (posts 0.5 STX bond)
(contract-call? .freightmesh register-actor "FastShip Logistics" u1 u500000)

;; Register a shipper (no bond required)
(contract-call? .freightmesh register-actor "Acme Corp" u0 u0)

;; Create a shipment
(contract-call? .freightmesh create-shipment
  "BOL-20260315-001"
  "Shanghai, CN"
  "Los Angeles, CA"
  "Electronic components"
  u450000
  u50000000
  u2)

;; Initiate a handoff to the carrier (status -> IN-TRANSIT = 1)
(contract-call? .freightmesh initiate-handoff u1 u1 "Shanghai Port" "Pacific Route" "Loaded on vessel" u1)
```

---

## Deployment

### Testnet Deployment

1. Configure your Stacks testnet account in `settings/Testnet.toml`.

2. Fund your deployer address with testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

3. Deploy using Clarinet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

4. Verify the deployment on the [Hiro Explorer (Testnet)](https://explorer.hiro.so/?chain=testnet) by searching for your deployer address.

### Mainnet Deployment

1. Ensure your `settings/Mainnet.toml` is configured with a funded mainnet deployer address.

2. Review the contract one final time and confirm:
   - `CONTRACT-OWNER` will be the deployer's principal and is the sole arbitrator.
   - The minimum bond constant `MIN-CUSTODY-BOND` (u100000 micro-STX = 0.1 STX) is appropriate for your network.
   - All string length limits and handoff/checkpoint caps are acceptable for your expected volumes.

3. Generate and review the deployment plan:

```bash
clarinet deployments generate --mainnet
```

4. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

5. Record the deployed contract address (`deployer.freightmesh`) and communicate it to all integration partners.

### Post-Deployment

After deployment, the contract owner should:

1. Register the owner's own principal as an actor (if the owner will also act as shipper or inspector).
2. Communicate the contract address to carriers, ports, warehouses, and consignees so they can call `register-actor` and begin posting bonds.
3. Establish an off-chain indexing service that watches `next-shipment-id`, `next-handoff-id`, and `next-dispute-id` via `get-next-ids` to build a queryable event history.

---

## Security Considerations

- **Contract owner is the sole arbitrator.** The current architecture places full trust in the deploying principal for dispute resolution. Production deployments should replace the single-owner model with a multi-sig scheme or decentralized governance contract.
- **Bond locking is not automatically enforced on handoff initiation.** The `bond-locked` field is reserved for future custody-locking logic. Integrators relying on bond locking must implement that logic as an upgrade.
- **Status advances before handoff confirmation.** `initiate-handoff` changes the shipment status immediately. A malicious custodian could advance status without the recipient ever calling `confirm-handoff`. Off-chain monitoring should flag handoffs that remain unconfirmed beyond a reasonable block threshold.
- **MAX-HANDOFFS and MAX-CHECKPOINTS are hard caps.** Shipments requiring more than 50 handoffs or 200 checkpoints will be blocked. Plan your logistics model accordingly.
- **Declared value is informational.** `declared-value` is stored but not enforced or escrowed by the contract. Bond slashing is based on the accused actor's bond, not the declared value of the shipment.

---

## License

This project is released under the MIT License. See `LICENSE` for full terms.