#lang info

(define name "waybill")
(define collection 'multi)
(define version "0.4.4")
(define release-version "0.4.4")
(define pkg-desc "Framework-neutral software packaging, signing and update primitives")
(define pkg-authors '(turlamai))
(define license 'MIT)
(define deps '(["base" #:version "9.0"] "net-lib" ["keel" #:version "0.4"] ["ed25519" #:version "0.1"]))
(define build-deps '("scribble-lib" "racket-doc" "rackunit-lib"))

;; The raco entry point executes on require; test the dispatcher separately.
(define test-omit-paths '("waybill-cli/main.rkt"))
