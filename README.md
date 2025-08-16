# ⚖️ Escrow for Legal Settlements

A secure, transparent smart contract for managing legal settlement escrows on the Stacks blockchain.

## 🏛️ Overview

This smart contract enables secure, automated escrow management for legal settlements between plaintiffs and defendants, with trusted arbitrators overseeing disputed cases.

## ✨ Features

- 🔐 **Secure Escrow Creation**: Lock funds until settlement terms are met
- 👥 **Multi-Party Agreement**: Both parties must agree before release
- ⚖️ **Arbitrator System**: Trusted third-party dispute resolution
- ⏰ **Time-Based Expiry**: Automatic refunds for expired agreements
- 🚨 **Emergency Controls**: Contract owner emergency release capability
- 💰 **Fee Management**: Built-in arbitration fee calculation
- 📊 **Bulk Operations**: Create multiple escrows in one transaction

## 🚀 Quick Start

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) installed
- Node.js and npm for testing

### Setup

```bash
git clone <repository-url>
cd Escrow-for-Legal-Settlements
clarinet check
npm install
npm test
```

## 📋 Contract Functions

### 🔧 Administrative Functions

#### `initialize-arbitrator`
Authorize a principal to act as an arbitrator (contract owner only).

```clarity
(contract-call? .escrow-contract initialize-arbitrator 'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ7)
```

### 💼 Core Escrow Functions

#### `create-escrow`
Create a new escrow with settlement terms.

```clarity
(contract-call? .escrow-contract create-escrow
  'SP1PLAINTIFF...  ;; plaintiff
  'SP2DEFENDANT...  ;; defendant  
  'SP3ARBITRATOR... ;; arbitrator
  u1000000         ;; amount in microSTX
  "Settlement for damages" ;; terms
  u1000            ;; duration in blocks
)
```

#### `plaintiff-agree-settlement` / `defendant-agree-settlement`
Both parties must agree for automatic settlement execution.

```clarity
(contract-call? .escrow-contract plaintiff-agree-settlement u1)
(contract-call? .escrow-contract defendant-agree-settlement u1)
```

### ⚖️ Dispute Resolution

#### `raise-dispute`
Either party can raise a dispute, requiring arbitrator intervention.

```clarity
(contract-call? .escrow-contract raise-dispute u1)
```

#### `arbitrator-decide`
Arbitrator makes final decision on disputed escrow.

```clarity
(contract-call? .escrow-contract arbitrator-decide u1 true) ;; true = defendant wins
```

#### `pay-arbitration-fee`
Pay required fee to arbitrator for dispute resolution.

```clarity
(contract-call? .escrow-contract pay-arbitration-fee u1)
```

### 🔄 Management Functions

#### `modify-settlement-terms`
Update settlement terms (resets agreement status).

```clarity
(contract-call? .escrow-contract modify-settlement-terms u1 "Updated terms")
```

#### `extend-escrow`
Extend escrow expiration time.

```clarity
(contract-call? .escrow-contract extend-escrow u1 u500) ;; add 500 blocks
```

#### `refund-expired-escrow`
Claim refund for expired escrow (anyone can call).

```clarity
(contract-call? .escrow-contract refund-expired-escrow u1)
```

### 📊 Query Functions

#### `get-escrow-details`
Get complete escrow information.

```clarity
(contract-call? .escrow-contract get-escrow-details u1)
```

#### `get-escrow-status`
Check current escrow status.

```clarity
(contract-call? .escrow-contract get-escrow-status u1)
```

#### `get-agreement-status`
Check agreement status of both parties.

```clarity
(contract-call? .escrow-contract get-agreement-status u1)
```

## 📈 Escrow States

- 🟡 **pending**: Waiting for both parties to agree
- 🔴 **disputed**: Dispute raised, awaiting arbitrator decision
- ⚖️ **arbitrated**: Arbitrator made decision
- ✅ **completed**: Successfully settled
- 🔙 **refunded**: Refunded to plaintiff
- ⏰ **expired-refunded**: Expired and refunded
- 🚨 **emergency-released**: Emergency release by contract owner

## 💡 Usage Examples

### Creating an Escrow
```bash
# Initialize arbitrator (contract owner only)
clarinet console
::add_contract escrow-contract contracts/Escrow-for-Legal-Settlements.clar
(contract-call? .escrow-contract initialize-arbitrator 'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ7)

# Create escrow
(contract-call? .escrow-contract create-escrow
  'SP1ABC... 'SP2DEF... 'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ7
  u5000000 "Payment for contract breach settlement" u2000)
```

### Settlement Process
```bash
# Both parties agree to terms
(contract-call? .escrow-contract plaintiff-agree-settlement u1)
(contract-call? .escrow-contract defendant-agree-settlement u1)
# Funds automatically released to defendant
```

### Dispute Resolution
```bash
# Raise dispute
(contract-call? .escrow-contract raise-dispute u1)

# Pay arbitration fee (5% of escrow amount)
(contract-call? .escrow-contract pay-arbitration-fee u1)

# Arbitrator decides
(contract-call? .escrow-contract arbitrator-decide u1 false) ;; false = plaintiff wins
```

## 🧪 Testing

Run the test suite:

```bash
npm install
npm test
```

## 🔒 Security Features

- ✅ Multi-signature approval process
- ✅ Time-locked escrows with automatic expiry
- ✅ Authorized arbitrator system
- ✅ Emergency release capability
- ✅ Input validation and error handling
- ✅ Secure fund management

## 📝 Error Codes

| Code | Description |
|------|-------------|
| u100 | Not authorized |
| u101 | Escrow not found |
| u102 | Escrow already exists |
| u103 | Insufficient funds |
| u104 | Escrow not pending |
| u105 | Escrow expired |
| u106 | Invalid party |
| u107 | Unauthorized release |
| u108 | Escrow already completed |
| u109 | Invalid amount |
| u110 | Dispute already raised |

## 🤝 Contributing

1. Fork the repository
2. Create a feature branch
3. Make changes and test thoroughly
4. Submit a pull request

## 📄 License

This project is licensed under the MIT License.
