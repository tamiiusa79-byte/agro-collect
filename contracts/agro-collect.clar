;; AgroCollect - Smart Farmer DAO for Collective Equipment Purchasing
;; A decentralized platform for farmers to pool resources and buy equipment collectively

;; Constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_INVALID_AMOUNT (err u101))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_MEMBER (err u103))
(define-constant ERR_NOT_MEMBER (err u104))
(define-constant ERR_INSUFFICIENT_STAKE (err u105))
(define-constant ERR_VOTING_PERIOD_ENDED (err u106))
(define-constant ERR_VOTING_PERIOD_ACTIVE (err u107))
(define-constant ERR_ALREADY_VOTED (err u108))
(define-constant ERR_PROPOSAL_NOT_APPROVED (err u109))
(define-constant ERR_FUNDING_PERIOD_ENDED (err u110))
(define-constant ERR_INSUFFICIENT_FUNDS (err u111))
(define-constant ERR_EQUIPMENT_NOT_AVAILABLE (err u112))
(define-constant ERR_INVALID_TIME_SLOT (err u113))
(define-constant ERR_SLOT_ALREADY_BOOKED (err u114))

(define-constant CONTRACT_OWNER tx-sender)
(define-constant MINIMUM_STAKE u100000000) ;; 100 STX in microSTX
(define-constant PROPOSAL_THRESHOLD u500000000) ;; 500 STX in microSTX  
(define-constant VOTING_PERIOD u1440) ;; ~10 days in blocks
(define-constant FUNDING_PERIOD u720) ;; ~5 days in blocks

;; Data Variables
(define-data-var dao-total-stake uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var equipment-counter uint u0)

;; Data Maps

;; Member information
(define-map members principal {
    stake: uint,
    join-block: uint,
    voting-power: uint,
    total-contributions: uint,
    active: bool
})

;; Proposal details
(define-map proposals uint {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    equipment-type: (string-ascii 50),
    cost: uint,
    funding-goal: uint,
    funds-raised: uint,
    start-block: uint,
    voting-end-block: uint,
    funding-end-block: uint,
    yes-votes: uint,
    no-votes: uint,
    total-votes: uint,
    status: (string-ascii 20), ;; "active", "approved", "rejected", "funded", "completed"
    equipment-id: (optional uint)
})

;; Vote tracking
(define-map votes { proposal-id: uint, voter: principal } {
    vote: bool, ;; true for yes, false for no
    voting-power: uint,
    block-height: uint
})

;; Proposal funding contributions
(define-map proposal-contributions { proposal-id: uint, contributor: principal } uint)

;; Equipment registry
(define-map equipment uint {
    name: (string-ascii 100),
    equipment-type: (string-ascii 50),
    purchase-cost: uint,
    proposal-id: uint,
    status: (string-ascii 20), ;; "available", "in-use", "maintenance"
    current-user: (optional principal),
    total-usage-hours: uint,
    maintenance-fund: uint
})

;; Usage scheduling
(define-map usage-schedule { equipment-id: uint, start-block: uint } {
    user: principal,
    end-block: uint,
    purpose: (string-ascii 200),
    status: (string-ascii 20) ;; "scheduled", "active", "completed"
})

;; Member voting history
(define-map member-vote-history principal (list 100 uint))

;; Public Functions

;; Join the DAO as a member
(define-public (join-dao (stake-amount uint))
    (let ((caller tx-sender))
        ;; Check minimum stake requirement
        (asserts! (>= stake-amount MINIMUM_STAKE) ERR_INVALID_AMOUNT)
        ;; Check if already a member
        (asserts! (is-none (map-get? members caller)) ERR_ALREADY_MEMBER)
        
        ;; Transfer stake to contract
        (try! (stx-transfer? stake-amount caller (as-contract tx-sender)))
        
        ;; Add member
        (map-set members caller {
            stake: stake-amount,
            join-block: stacks-block-height,
            voting-power: (calculate-voting-power stake-amount),
            total-contributions: u0,
            active: true
        })
        
        ;; Update total stake
        (var-set dao-total-stake (+ (var-get dao-total-stake) stake-amount))
        
        (print { event: "member-joined", member: caller, stake: stake-amount })
        (ok true)
    )
)

;; Create a new equipment proposal
(define-public (create-proposal 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (equipment-type (string-ascii 50))
    (cost uint)
    (funding-goal uint))
    (let (
        (caller tx-sender)
        (proposal-id (+ (var-get proposal-counter) u1))
        (member-info (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
    )
        ;; Check if member has sufficient stake for proposal
        (asserts! (>= (get stake member-info) PROPOSAL_THRESHOLD) ERR_INSUFFICIENT_STAKE)
        (asserts! (> cost u0) ERR_INVALID_AMOUNT)
        (asserts! (>= funding-goal cost) ERR_INVALID_AMOUNT)
        
        ;; Create proposal
        (map-set proposals proposal-id {
            proposer: caller,
            title: title,
            description: description,
            equipment-type: equipment-type,
            cost: cost,
            funding-goal: funding-goal,
            funds-raised: u0,
            start-block: stacks-block-height,
            voting-end-block: (+ stacks-block-height VOTING_PERIOD),
            funding-end-block: (+ stacks-block-height VOTING_PERIOD FUNDING_PERIOD),
            yes-votes: u0,
            no-votes: u0,
            total-votes: u0,
            status: "active",
            equipment-id: none
        })
        
        ;; Increment proposal counter
        (var-set proposal-counter proposal-id)
        
        (print { event: "proposal-created", proposal-id: proposal-id, proposer: caller })
        (ok proposal-id)
    )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
    (let (
        (caller tx-sender)
        (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
        (member-info (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
        (voting-power (get voting-power member-info))
    )
        ;; Check voting period is active
        (asserts! (<= stacks-block-height (get voting-end-block proposal)) ERR_VOTING_PERIOD_ENDED)
        ;; Check hasn't already voted
        (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: caller })) ERR_ALREADY_VOTED)
        
        ;; Record vote
        (map-set votes { proposal-id: proposal-id, voter: caller } {
            vote: vote,
            voting-power: voting-power,
            block-height: stacks-block-height
        })
        
        ;; Update proposal vote counts
        (map-set proposals proposal-id (merge proposal {
            yes-votes: (if vote (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
            no-votes: (if vote (get no-votes proposal) (+ (get no-votes proposal) voting-power)),
            total-votes: (+ (get total-votes proposal) voting-power)
        }))
        
        ;; Update member voting history
        (update-member-voting-history caller proposal-id)
        
        (print { event: "vote-cast", proposal-id: proposal-id, voter: caller, vote: vote })
        (ok true)
    )
)

;; Finalize proposal voting
(define-public (finalize-proposal (proposal-id uint))
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
        (yes-votes (get yes-votes proposal))
        (no-votes (get no-votes proposal))
        (total-votes (get total-votes proposal))
    )
        ;; Check voting period has ended
        (asserts! (> stacks-block-height (get voting-end-block proposal)) ERR_VOTING_PERIOD_ACTIVE)
        ;; Check proposal is still active
        (asserts! (is-eq (get status proposal) "active") ERR_NOT_AUTHORIZED)
        
        ;; Determine if proposal passed (simple majority)
        (let ((approved (> yes-votes no-votes)))
            (map-set proposals proposal-id (merge proposal {
                status: (if approved "approved" "rejected")
            }))
            
            (print { event: "proposal-finalized", proposal-id: proposal-id, approved: approved })
            (ok approved)
        )
    )
)

;; Fund an approved proposal
(define-public (fund-proposal (proposal-id uint) (amount uint))
    (let (
        (caller tx-sender)
        (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
        (member-info (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
        (current-contribution (default-to u0 (map-get? proposal-contributions { proposal-id: proposal-id, contributor: caller })))
    )
        ;; Check proposal is approved
        (asserts! (is-eq (get status proposal) "approved") ERR_PROPOSAL_NOT_APPROVED)
        ;; Check funding period hasn't ended
        (asserts! (<= stacks-block-height (get funding-end-block proposal)) ERR_FUNDING_PERIOD_ENDED)
        ;; Check amount is valid
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        
        ;; Transfer funds to contract
        (try! (stx-transfer? amount caller (as-contract tx-sender)))
        
        ;; Update contribution record
        (map-set proposal-contributions { proposal-id: proposal-id, contributor: caller } (+ current-contribution amount))
        
        ;; Update member total contributions
        (map-set members caller (merge member-info {
            total-contributions: (+ (get total-contributions member-info) amount)
        }))
        
        ;; Update proposal funds
        (let ((new-funds-raised (+ (get funds-raised proposal) amount)))
            (map-set proposals proposal-id (merge proposal {
                funds-raised: new-funds-raised,
                status: (if (>= new-funds-raised (get funding-goal proposal)) "funded" (get status proposal))
            }))
            
            ;; If fully funded, create equipment entry
            (if (>= new-funds-raised (get funding-goal proposal))
                (begin
                    (create-equipment proposal-id)
                    (ok true)
                )
                (ok true)
            )
        )
    )
)

;; Schedule equipment usage
(define-public (schedule-usage 
    (equipment-id uint)
    (start-block uint)
    (duration-blocks uint)
    (purpose (string-ascii 200)))
    (let (
        (caller tx-sender)
        (equipment-info (unwrap! (map-get? equipment equipment-id) ERR_EQUIPMENT_NOT_AVAILABLE))
        (member-info (unwrap! (map-get? members caller) ERR_NOT_MEMBER))
        (end-block (+ start-block duration-blocks))
    )
        ;; Check equipment is available
        (asserts! (is-eq (get status equipment-info) "available") ERR_EQUIPMENT_NOT_AVAILABLE)
        ;; Check time slot is valid
        (asserts! (> start-block stacks-block-height) ERR_INVALID_TIME_SLOT)
        (asserts! (> duration-blocks u0) ERR_INVALID_TIME_SLOT)
        ;; Check slot isn't already booked
        (asserts! (is-none (map-get? usage-schedule { equipment-id: equipment-id, start-block: start-block })) ERR_SLOT_ALREADY_BOOKED)
        
        ;; Schedule usage
        (map-set usage-schedule { equipment-id: equipment-id, start-block: start-block } {
            user: caller,
            end-block: end-block,
            purpose: purpose,
            status: "scheduled"
        })
        
        (print { event: "usage-scheduled", equipment-id: equipment-id, user: caller, start-block: start-block })
        (ok true)
    )
)

;; Read-only Functions

;; Get member information
(define-read-only (get-member-info (member principal))
    (map-get? members member)
)

;; Get proposal details
(define-read-only (get-proposal-details (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Get equipment status
(define-read-only (get-equipment-status (equipment-id uint))
    (map-get? equipment equipment-id)
)

;; Get DAO statistics
(define-read-only (get-dao-stats)
    {
        total-stake: (var-get dao-total-stake),
        total-proposals: (var-get proposal-counter),
        total-equipment: (var-get equipment-counter),
        contract-balance: (stx-get-balance (as-contract tx-sender))
    }
)

;; Get member's vote on a proposal
(define-read-only (get-member-vote (proposal-id uint) (member principal))
    (map-get? votes { proposal-id: proposal-id, voter: member })
)

;; Get member's contribution to a proposal
(define-read-only (get-member-contribution (proposal-id uint) (member principal))
    (map-get? proposal-contributions { proposal-id: proposal-id, contributor: member })
)

;; Get usage schedule for equipment
(define-read-only (get-usage-schedule (equipment-id uint) (start-block uint))
    (map-get? usage-schedule { equipment-id: equipment-id, start-block: start-block })
)

;; Check if member can vote (has sufficient stake and is active)
(define-read-only (can-member-vote (member principal))
    (match (map-get? members member)
        member-info (and (get active member-info) (>= (get stake member-info) MINIMUM_STAKE))
        false
    )
)

;; Private Functions

;; Calculate voting power based on stake and participation
(define-private (calculate-voting-power (stake uint))
    (/ (* stake u100) MINIMUM_STAKE) ;; Base voting power on stake multiple
)

;; Create equipment after successful funding
(define-private (create-equipment (proposal-id uint))
    (let (
        (proposal (unwrap-panic (map-get? proposals proposal-id)))
        (equipment-id (+ (var-get equipment-counter) u1))
    )
        ;; Create equipment entry
        (map-set equipment equipment-id {
            name: (get title proposal),
            equipment-type: (get equipment-type proposal),
            purchase-cost: (get cost proposal),
            proposal-id: proposal-id,
            status: "available",
            current-user: none,
            total-usage-hours: u0,
            maintenance-fund: u0
        })
        
        ;; Update equipment counter
        (var-set equipment-counter equipment-id)
        
        ;; Link equipment to proposal
        (map-set proposals proposal-id (merge proposal {
            equipment-id: (some equipment-id),
            status: "completed"
        }))
        
        (print { event: "equipment-created", equipment-id: equipment-id, proposal-id: proposal-id })
        equipment-id
    )
)

;; Update member voting history
(define-private (update-member-voting-history (member principal) (proposal-id uint))
    (let (
        (current-history (default-to (list) (map-get? member-vote-history member)))
    )
        (map-set member-vote-history member (unwrap-panic (as-max-len? (append current-history proposal-id) u100)))
        true
    )
)

;; Administrative Functions (Contract Owner Only)

;; Emergency pause for maintenance
(define-public (emergency-pause-member (member principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (match (map-get? members member)
            member-info (begin
                (map-set members member (merge member-info { active: false }))
                (ok true)
            )
            ERR_NOT_MEMBER
        )
    )
)

;; Update equipment status for maintenance
(define-public (update-equipment-status (equipment-id uint) (new-status (string-ascii 20)))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (match (map-get? equipment equipment-id)
            equipment-info (begin
                (map-set equipment equipment-id (merge equipment-info { status: new-status }))
                (ok true)
            )
            ERR_EQUIPMENT_NOT_AVAILABLE
        )
    )
)

;; title: agro-collect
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

