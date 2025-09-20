;; Reputation Scoring Smart Contract
;; Transparent rating and review system for freelance marketplace

;; Error codes
(define-constant ERR_UNAUTHORIZED (err u600))
(define-constant ERR_PROFILE_NOT_FOUND (err u601))
(define-constant ERR_INVALID_RATING (err u602))
(define-constant ERR_REVIEW_EXISTS (err u603))
(define-constant ERR_SELF_REVIEW (err u604))
(define-constant ERR_INVALID_SKILL (err u605))
(define-constant ERR_CERTIFICATION_EXISTS (err u606))
(define-constant ERR_INVALID_PERIOD (err u607))
(define-constant ERR_ENDORSEMENT_EXISTS (err u608))
(define-constant ERR_INSUFFICIENT_HISTORY (err u609))

;; Constants
(define-constant MIN_RATING u1)
(define-constant MAX_RATING u5)
(define-constant MIN_PROJECTS_FOR_SCORE u3)
(define-constant SKILL_CATEGORIES u20) ;; Total number of skill categories
(define-constant ENDORSEMENT_WEIGHT u10) ;; Weight of endorsements in reputation
(define-constant PROJECT_COMPLETION_WEIGHT u40) ;; Weight of completion rate
(define-constant QUALITY_WEIGHT u30) ;; Weight of quality ratings
(define-constant RELIABILITY_WEIGHT u20) ;; Weight of on-time delivery
(define-constant MAX_SKILLS_PER_USER u15)

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var total-profiles uint u0)
(define-data-var total-reviews uint u0)
(define-data-var total-endorsements uint u0)

;; User profile structure
(define-map user-profiles
  { user: principal }
  {
    display-name: (string-ascii 100),
    bio: (string-ascii 500),
    portfolio-hash: (optional (buff 32)),
    hourly-rate: uint,
    skills: (list 15 uint), ;; Skill category IDs
    skill-levels: (list 15 uint), ;; 1-10 proficiency levels
    total-projects: uint,
    completed-projects: uint,
    total-earnings: uint,
    average-rating: uint, ;; Scaled by 100 (500 = 5.00)
    reputation-score: uint, ;; 0-1000 scale
    last-active: uint,
    profile-created: uint,
    is-verified: bool
  }
)

;; Review structure
(define-map reviews
  { review-id: uint }
  {
    project-id: uint,
    reviewer: principal,
    reviewee: principal,
    rating: uint, ;; 1-5 scale
    quality-score: uint, ;; 1-5 scale  
    communication-score: uint, ;; 1-5 scale
    timeliness-score: uint, ;; 1-5 scale
    comment: (string-ascii 1000),
    response: (optional (string-ascii 500)),
    review-date: uint,
    is-client-review: bool ;; true if client reviewing freelancer
  }
)

;; Skill endorsements
(define-map endorsements
  { endorser: principal, endorsee: principal, skill-id: uint }
  {
    endorsement-date: uint,
    endorser-reputation: uint, ;; Reputation of endorser at time of endorsement
    weight: uint ;; Calculated weight based on endorser's credibility
  }
)

;; Certifications and achievements
(define-map certifications
  { user: principal, certification-id: uint }
  {
    title: (string-ascii 200),
    issuer: (string-ascii 100),
    issue-date: uint,
    expiry-date: (optional uint),
    verification-hash: (buff 32),
    skill-categories: (list 5 uint),
    is-verified: bool
  }
)

;; Project completion tracking
(define-map project-history
  { user: principal, project-id: uint }
  {
    role: (string-ascii 20), ;; "client" or "freelancer"
    project-value: uint,
    completion-date: uint,
    was-on-time: bool,
    was-completed: bool,
    final-rating: uint
  }
)

;; Skill categories and metadata
(define-map skill-categories
  { skill-id: uint }
  {
    name: (string-ascii 100),
    parent-category: (optional uint),
    description: (string-ascii 300),
    is-active: bool
  }
)

;; User statistics aggregation
(define-map user-stats
  { user: principal }
  {
    total-reviews-received: uint,
    total-reviews-given: uint,
    average-project-value: uint,
    on-time-delivery-rate: uint, ;; Percentage scaled by 100
    repeat-client-rate: uint, ;; Percentage of repeat clients
    response-time: uint, ;; Average response time in blocks
    dispute-rate: uint ;; Percentage of projects with disputes
  }
)

;; Read-only functions

(define-read-only (get-user-profile (user principal))
  (map-get? user-profiles { user: user })
)

(define-read-only (get-review (review-id uint))
  (map-get? reviews { review-id: review-id })
)

(define-read-only (get-user-stats (user principal))
  (default-to
    { total-reviews-received: u0, total-reviews-given: u0, average-project-value: u0, on-time-delivery-rate: u0, repeat-client-rate: u0, response-time: u0, dispute-rate: u0 }
    (map-get? user-stats { user: user })
  )
)

(define-read-only (get-certification (user principal) (cert-id uint))
  (map-get? certifications { user: user, certification-id: cert-id })
)

(define-read-only (get-endorsement (endorser principal) (endorsee principal) (skill-id uint))
  (map-get? endorsements { endorser: endorser, endorsee: endorsee, skill-id: skill-id })
)

(define-read-only (get-skill-category (skill-id uint))
  (map-get? skill-categories { skill-id: skill-id })
)

(define-read-only (get-platform-stats)
  {
    total-profiles: (var-get total-profiles),
    total-reviews: (var-get total-reviews),
    total-endorsements: (var-get total-endorsements),
    owner: (var-get contract-owner)
  }
)

(define-read-only (calculate-reputation-score (user principal))
  (let (
    (profile (unwrap! (map-get? user-profiles { user: user }) (err u404)))
    (stats (get-user-stats user))
    (completion-rate (if (> (get total-projects profile) u0)
      (/ (* (get completed-projects profile) u100) (get total-projects profile))
      u0))
    (quality-component (/ (* (get average-rating profile) QUALITY_WEIGHT) u100))
    (completion-component (/ (* completion-rate PROJECT_COMPLETION_WEIGHT) u100))
    (reliability-component (/ (* (get on-time-delivery-rate stats) RELIABILITY_WEIGHT) u100))
  )
    (ok (+ (+ quality-component completion-component) reliability-component))
  )
)

(define-read-only (get-user-skill-level (user principal) (skill-id uint))
  (match (map-get? user-profiles { user: user })
    profile-data
      (let (
        (skills (get skills profile-data))
        (levels (get skill-levels profile-data))
        (skill-index (index-of? skills skill-id))
      )
        (match skill-index
          index (element-at? levels index)
          none
        )
      )
    none
  )
)

(define-read-only (count-skill-endorsements (user principal) (skill-id uint))
  ;; This would require iterating through endorsements in a real implementation
  ;; Simplified for demonstration
  (ok u0)
)

;; Public functions

(define-public (create-profile
  (display-name (string-ascii 100))
  (bio (string-ascii 500))
  (hourly-rate uint)
  (skills (list 15 uint))
  (skill-levels (list 15 uint))
)
  (let (
    (user tx-sender)
    (existing-profile (map-get? user-profiles { user: user }))
  )
    (asserts! (is-none existing-profile) ERR_REVIEW_EXISTS)
    (asserts! (is-eq (len skills) (len skill-levels)) ERR_INVALID_SKILL)
    (asserts! (<= (len skills) MAX_SKILLS_PER_USER) ERR_INVALID_SKILL)
    (asserts! (> hourly-rate u0) ERR_INVALID_RATING)
    
    (map-set user-profiles
      { user: user }
      {
        display-name: display-name,
        bio: bio,
        portfolio-hash: none,
        hourly-rate: hourly-rate,
        skills: skills,
        skill-levels: skill-levels,
        total-projects: u0,
        completed-projects: u0,
        total-earnings: u0,
        average-rating: u0,
        reputation-score: u0,
        last-active: block-height,
        profile-created: block-height,
        is-verified: false
      }
    )
    
    ;; Initialize user stats
    (map-set user-stats
      { user: user }
      {
        total-reviews-received: u0,
        total-reviews-given: u0,
        average-project-value: u0,
        on-time-delivery-rate: u100, ;; Start with perfect rating
        repeat-client-rate: u0,
        response-time: u0,
        dispute-rate: u0
      }
    )
    
    (var-set total-profiles (+ (var-get total-profiles) u1))
    (ok true)
  )
)

(define-public (submit-review
  (project-id uint)
  (reviewee principal)
  (rating uint)
  (quality-score uint)
  (communication-score uint)
  (timeliness-score uint)
  (comment (string-ascii 1000))
  (is-client-review bool)
)
  (let (
    (reviewer tx-sender)
    (review-id (+ (var-get total-reviews) u1))
  )
    (asserts! (not (is-eq reviewer reviewee)) ERR_SELF_REVIEW)
    (asserts! (and (>= rating MIN_RATING) (<= rating MAX_RATING)) ERR_INVALID_RATING)
    (asserts! (and (>= quality-score MIN_RATING) (<= quality-score MAX_RATING)) ERR_INVALID_RATING)
    (asserts! (and (>= communication-score MIN_RATING) (<= communication-score MAX_RATING)) ERR_INVALID_RATING)
    (asserts! (and (>= timeliness-score MIN_RATING) (<= timeliness-score MAX_RATING)) ERR_INVALID_RATING)
    
    ;; Create review
    (map-set reviews
      { review-id: review-id }
      {
        project-id: project-id,
        reviewer: reviewer,
        reviewee: reviewee,
        rating: rating,
        quality-score: quality-score,
        communication-score: communication-score,
        timeliness-score: timeliness-score,
        comment: comment,
        response: none,
        review-date: block-height,
        is-client-review: is-client-review
      }
    )
    
    ;; Update reviewee's profile
    (try! (update-user-rating reviewee rating))
    
    ;; Update reviewer stats
    (let (
      (reviewer-stats (get-user-stats reviewer))
    )
      (map-set user-stats
        { user: reviewer }
        (merge reviewer-stats {
          total-reviews-given: (+ (get total-reviews-given reviewer-stats) u1)
        })
      )
    )
    
    ;; Update reviewee stats
    (let (
      (reviewee-stats (get-user-stats reviewee))
    )
      (map-set user-stats
        { user: reviewee }
        (merge reviewee-stats {
          total-reviews-received: (+ (get total-reviews-received reviewee-stats) u1)
        })
      )
    )
    
    (var-set total-reviews review-id)
    (ok review-id)
  )
)

(define-private (update-user-rating (user principal) (new-rating uint))
  (let (
    (profile (unwrap! (map-get? user-profiles { user: user }) ERR_PROFILE_NOT_FOUND))
    (current-avg (get average-rating profile))
    (review-count (get total-reviews-received (get-user-stats user)))
    (new-avg (if (is-eq review-count u0)
      (* new-rating u100) ;; First review, scale to 100
      (/ (+ (* current-avg review-count) (* new-rating u100)) (+ review-count u1))))
  )
    (map-set user-profiles
      { user: user }
      (merge profile {
        average-rating: new-avg,
        last-active: block-height
      })
    )
    (ok true)
  )
)

(define-public (endorse-skill
  (endorsee principal)
  (skill-id uint)
)
  (let (
    (endorser tx-sender)
    (existing-endorsement (map-get? endorsements { endorser: endorser, endorsee: endorsee, skill-id: skill-id }))
    (endorser-profile (unwrap! (map-get? user-profiles { user: endorser }) ERR_PROFILE_NOT_FOUND))
    (endorsee-profile (unwrap! (map-get? user-profiles { user: endorsee }) ERR_PROFILE_NOT_FOUND))
  )
    (asserts! (not (is-eq endorser endorsee)) ERR_SELF_REVIEW)
    (asserts! (is-none existing-endorsement) ERR_ENDORSEMENT_EXISTS)
    (asserts! (<= skill-id SKILL_CATEGORIES) ERR_INVALID_SKILL)
    (asserts! (>= (get reputation-score endorser-profile) u100) ERR_INSUFFICIENT_HISTORY) ;; Min reputation to endorse
    
    (let (
      (endorser-reputation (get reputation-score endorser-profile))
      (endorsement-weight (/ endorser-reputation u100)) ;; Scale down reputation for weight
    )
      (map-set endorsements
        { endorser: endorser, endorsee: endorsee, skill-id: skill-id }
        {
          endorsement-date: block-height,
          endorser-reputation: endorser-reputation,
          weight: endorsement-weight
        }
      )
    )
    
    (var-set total-endorsements (+ (var-get total-endorsements) u1))
    (ok true)
  )
)

(define-public (update-profile
  (display-name (optional (string-ascii 100)))
  (bio (optional (string-ascii 500)))
  (hourly-rate (optional uint))
  (portfolio-hash (optional (buff 32)))
)
  (let (
    (user tx-sender)
    (profile (unwrap! (map-get? user-profiles { user: user }) ERR_PROFILE_NOT_FOUND))
  )
    (map-set user-profiles
      { user: user }
      (merge profile {
        display-name: (default-to (get display-name profile) display-name),
        bio: (default-to (get bio profile) bio),
        hourly-rate: (default-to (get hourly-rate profile) hourly-rate),
        portfolio-hash: (if (is-some portfolio-hash) portfolio-hash (get portfolio-hash profile)),
        last-active: block-height
      })
    )
    (ok true)
  )
)

(define-public (add-certification
  (title (string-ascii 200))
  (issuer (string-ascii 100))
  (expiry-date (optional uint))
  (verification-hash (buff 32))
  (cert-skill-categories (list 5 uint))
)
  (let (
    (user tx-sender)
    (cert-id (+ (get total-reviews-received (get-user-stats user)) u1000)) ;; Generate unique ID
  )
    (asserts! (is-some (map-get? user-profiles { user: user })) ERR_PROFILE_NOT_FOUND)
    (asserts! (> (len title) u0) ERR_INVALID_SKILL)
    
    (map-set certifications
      { user: user, certification-id: cert-id }
      {
        title: title,
        issuer: issuer,
        issue-date: block-height,
        expiry-date: expiry-date,
        verification-hash: verification-hash,
        skill-categories: cert-skill-categories,
        is-verified: false ;; Requires admin verification
      }
    )
    
    (ok cert-id)
  )
)

(define-public (record-project-completion
  (user principal)
  (project-id uint)
  (role (string-ascii 20))
  (project-value uint)
  (was-on-time bool)
  (was-completed bool)
  (final-rating uint)
)
  (let (
    (caller tx-sender)
    (profile (unwrap! (map-get? user-profiles { user: user }) ERR_PROFILE_NOT_FOUND))
  )
    ;; Only contract owner or authorized contracts can record project completion
    (asserts! (is-eq caller (var-get contract-owner)) ERR_UNAUTHORIZED)
    
    ;; Record project history
    (map-set project-history
      { user: user, project-id: project-id }
      {
        role: role,
        project-value: project-value,
        completion-date: block-height,
        was-on-time: was-on-time,
        was-completed: was-completed,
        final-rating: final-rating
      }
    )
    
    ;; Update user profile
    (let (
      (new-total (+ (get total-projects profile) u1))
      (new-completed (if was-completed (+ (get completed-projects profile) u1) (get completed-projects profile)))
      (new-earnings (if was-completed (+ (get total-earnings profile) project-value) (get total-earnings profile)))
    )
      (map-set user-profiles
        { user: user }
        (merge profile {
          total-projects: new-total,
          completed-projects: new-completed,
          total-earnings: new-earnings,
          last-active: block-height
        })
      )
    )
    
    ;; Update user statistics
    (let (
      (stats (get-user-stats user))
      (total-projects (+ (get total-projects profile) u1))
      (on-time-count (if was-on-time u1 u0))
      (new-on-time-rate (/ (* (+ (* (get on-time-delivery-rate stats) (- total-projects u1)) (* on-time-count u100)) u100) total-projects))
    )
      (map-set user-stats
        { user: user }
        (merge stats {
          on-time-delivery-rate: new-on-time-rate,
          average-project-value: (/ (+ (* (get average-project-value stats) (- total-projects u1)) project-value) total-projects)
        })
      )
    )
    
    ;; Recalculate reputation score
    (let (
      (new-reputation (unwrap! (calculate-reputation-score user) ERR_INVALID_RATING))
    )
      (map-set user-profiles
        { user: user }
        (merge profile { reputation-score: new-reputation })
      )
    )
    
    (ok true)
  )
)

(define-public (create-skill-category
  (skill-id uint)
  (name (string-ascii 100))
  (parent-category (optional uint))
  (description (string-ascii 300))
)
  (let (
    (caller tx-sender)
  )
    (asserts! (is-eq caller (var-get contract-owner)) ERR_UNAUTHORIZED)
    (asserts! (<= skill-id SKILL_CATEGORIES) ERR_INVALID_SKILL)
    
    (map-set skill-categories
      { skill-id: skill-id }
      {
        name: name,
        parent-category: parent-category,
        description: description,
        is-active: true
      }
    )
    
    (ok true)
  )
)

(define-public (verify-certification (user principal) (cert-id uint) (verified bool))
  (let (
    (caller tx-sender)
    (cert (unwrap! (map-get? certifications { user: user, certification-id: cert-id }) ERR_PROFILE_NOT_FOUND))
  )
    (asserts! (is-eq caller (var-get contract-owner)) ERR_UNAUTHORIZED)
    
    (map-set certifications
      { user: user, certification-id: cert-id }
      (merge cert { is-verified: verified })
    )
    
    ;; Update user verification status if they have verified certs
    (if verified
      (let (
        (profile (unwrap! (map-get? user-profiles { user: user }) ERR_PROFILE_NOT_FOUND))
      )
        (map-set user-profiles
          { user: user }
          (merge profile { is-verified: true })
        )
      )
      true
    )
    
    (ok true)
  )
)

(define-public (update-contract-owner (new-owner principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_UNAUTHORIZED)
    (var-set contract-owner new-owner)
    (ok true)
  )
)

;; Initialize contract
(begin
  (var-set contract-owner tx-sender)
)


;; title: reputation-scoring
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

