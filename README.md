# SafeChain Smart Contract

### Multi-Party Escrow and Dispute Resolution System

## Overview

**SafeChain** is a decentralized escrow system built on the Stacks blockchain. It facilitates secure, trust-minimized transactions between buyers, sellers, and arbiters. The contract ensures transparent fund handling, verifiable dispute resolution, and detailed transaction tracking through on-chain records.

SafeChain allows parties to create and manage escrow agreements, deposit funds, confirm delivery, raise disputes, and resolve conflicts through registered arbiters. It also includes an emergency pause mechanism and a detailed transaction history system for complete transparency.

---

## Key Features

### 1. Escrow Creation and Funding

* Buyers or sellers can create escrow agreements defining participants, transaction amount, duration, and metadata.
* Funds are deposited into the contract using STX transfers.
* Each escrow has a unique identifier and detailed on-chain tracking.

### 2. Arbiter Registration and Reputation

* Arbiters register with a name and fee rate.
* Their performance is tracked across resolved disputes.
* Reputation is updated based on dispute outcomes, supporting future trust evaluations.

### 3. Transaction Lifecycle

* **Created:** Escrow is initialized but not funded.
* **Funded:** STX has been deposited into escrow.
* **Completed:** Both buyer and seller confirmed fulfillment.
* **Disputed:** Either party raises a dispute.
* **Resolved:** Arbiter finalizes fund distribution.
* **Refunded:** Funds are returned if expired or canceled before funding.

### 4. Dispute Resolution

* Either participant may file a dispute, providing a detailed UTF-8 reason.
* The assigned arbiter resolves it by allocating percentages between buyer and seller.
* Funds are automatically distributed according to resolution terms, minus protocol and arbiter fees.

### 5. Fee and Distribution Structure

* **Protocol Fee:** A percentage of the total escrow amount sent to the platform owner.
* **Arbiter Fee:** A fee paid to the arbiter based on their registered rate.
* **Seller and Buyer Share:** Remaining amount distributed per the arbiter’s ruling.

### 6. Emergency and Administrative Controls

* Contract owner can pause or unpause operations.
* Emergency mode halts all non-admin functions.
* Owner can update the protocol fee or the designated fee recipient.

### 7. Audit and Transparency

* Every escrow action is recorded in `transaction-history`.
* Deposits, disputes, and resolutions are permanently traceable.
* Data maps and sequence tracking ensure verifiable event order.

---

## Data Structures

### Maps

* **escrows:** Stores all escrow agreements and their metadata.
* **arbiters:** Holds registered arbiters with fee rates and reputations.
* **deposits:** Tracks deposits linked to specific escrows.
* **escrow-participants:** Records each participant’s role and join time.
* **transaction-history:** Logs every action for transparency.
* **transaction-sequences:** Keeps sequence numbers for chronological tracking.

### Variables

* `next-escrow-id` – Auto-incrementing ID for escrows.
* `protocol-fee` – Fee percentage applied to every escrow.
* `fee-recipient` – Recipient of the protocol fee.
* `contract-paused` – Indicates whether the contract is paused.
* `emergency-mode` – Indicates an emergency freeze state.
* `total-escrows-created` and `total-volume` – Track system-level statistics.

---

## Core Functions

### Escrow Lifecycle

* **`create-escrow`** – Initializes a new escrow.
* **`fund-escrow`** – Deposits STX to activate the escrow.
* **`confirm-completion`** – Buyer and seller confirm fulfillment.
* **`refund-escrow`** – Refunds funds under specific conditions.

### Dispute Management

* **`file-dispute`** – Raises a dispute with a detailed UTF-8 reason.
* **`resolve-dispute`** – Allows arbiter to determine outcome and distribute funds.

### Arbiter Management

* **`register-arbiter`** – Registers a new arbiter profile.
* **`update-arbiter-profile`** – Updates an arbiter’s name or fee rate.
* **`toggle-arbiter-status`** – Activates or deactivates arbiter participation.

### Administration

* **`pause-contract` / `unpause-contract`** – Temporarily halts or resumes operations.
* **`update-protocol-fee`** – Adjusts protocol fee within set limits.
* **`update-fee-recipient`** – Changes protocol fee recipient.
* **`emergency-pause` / `emergency-unpause`** – Emergency safety controls.

### Read-only Queries

* `get-escrow` – Returns details of a specific escrow.
* `get-arbiter` – Fetches an arbiter’s profile.
* `get-deposit` – Retrieves deposit details for an escrow.
* `get-participant-role` – Identifies a participant’s role in an escrow.
* `get-transaction-history` – Fetches a transaction record by sequence.
* `get-contract-info` and `get-contract-stats` – Display key operational metrics.

---

## Safety and Validation

* Input parameters are validated against limits for amount, duration, and string lengths.
* Contract prevents self-referential principals and invalid addresses.
* Escrow expiry and status checks ensure funds are never mishandled.
* Paused and emergency states prevent unsafe actions during critical events.

---

## Summary

SafeChain ensures secure, transparent, and fair multi-party transactions on the blockchain. Its architecture combines escrow management, arbiter reputation, and on-chain auditability to minimize disputes and increase transactional trust. It is built to support marketplaces, freelancing platforms, and any application requiring verifiable fund protection between multiple participants.
