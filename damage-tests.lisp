;; Damaged input: DECOMPRESS signals a CHIPZ:DECOMPRESSION-ERROR, or decodes
;; what libbzip2 / zlib decode.  Never a TYPE-ERROR or a SIMPLE-ERROR.
;; running the tests requires only ASDF and chipz; no test files.
;; how to run the tests:
;;   - load this file, damage-tests.lisp, into your lisp environment
;;   - execute (chipz-damage-tests:run-damage-tests); it returns T when all pass

(asdf:oos 'asdf:load-op "chipz")

(defpackage :chipz-damage-tests
  (:use :cl :chipz)
  (:export #:run-damage-tests))

(in-package :chipz-damage-tests)

(defun octets (list)
  (coerce list '(simple-array (unsigned-byte 8) (*))))

(defparameter *hello* (octets '(104 101 108 108 111 10)))

;; printf 'hello\n' | bzip2
(defparameter *hello-bzip2*
  (octets '(66 90 104 57 49 65 89 38 83 89 193 192 128 226 0 0 1 65 0 0 16 2
            68 160 0 48 205 0 195 70 41 151 23 114 69 56 80 144 193 192 128 226)))

;; gzip.compress(b'hello\n', mtime=0) in Python
(defparameter *hello-gzip*
  (octets '(31 139 8 0 0 0 0 0 0 255 203 72 205 201 201 231 2 0
            32 48 58 54 6 0 0 0)))

(defun damaged (octets index mask)
  (let ((copy (copy-seq octets)))
    (setf (aref copy index) (logxor (aref copy index) mask))
    copy))

(defun outcome (format octets)
  "The decoded octets, :DECOMPRESSION-ERROR for any DECOMPRESSION-ERROR,
or the type of any other error."
  (handler-case (decompress nil format octets)
    (decompression-error () :decompression-error)
    (error (e) (type-of e))))

(defun signals-p (condition-type format octets)
  (handler-case (progn (decompress nil format octets) nil)
    (error (e) (typep e condition-type))))

(defun decodes-p (format octets)
  (equalp *hello* (outcome format octets)))

(defun test/bzip2-damaged-bytes ()
  "Every octet after the stream header, XORed with each of four masks."
  (loop for index from 4 below (length *hello-bzip2*)
        always (loop for mask in '(#x01 #x10 #x5a #xff)
                     for got = (outcome 'bzip2 (damaged *hello-bzip2* index mask))
                     always (or (eq got :decompression-error) (equalp got *hello*)))))

(defun test/bzip2-bad-block-crc ()
  (signals-p 'invalid-checksum-error 'bzip2 (damaged *hello-bzip2* 12 #x5a)))

(defun test/bzip2-randomized-block ()
  "The randomized bit set: libbzip2 still decodes the block."
  (decodes-p 'bzip2 (damaged *hello-bzip2* 14 #x80)))

(defun test/bzip2-truncated ()
  (loop for end in '(4 10 20 30 41)
        always (signals-p 'decompression-error 'bzip2 (subseq *hello-bzip2* 0 end))))

(defun test/gzip-extra-field ()
  "FEXTRA set, XLEN 3, extra field \"abc\"."
  (decodes-p 'gzip (octets '(31 139 8 4 0 0 0 0 0 255 3 0 97 98 99
                             203 72 205 201 201 231 2 0
                             32 48 58 54 6 0 0 0))))

(defun test/gzip-bad-method ()
  (signals-p 'invalid-gzip-header-error 'gzip (damaged *hello-gzip* 2 #x0f)))

(defun test/gzip-bad-isize ()
  (and (signals-p 'invalid-checksum-error 'gzip (damaged *hello-gzip* 22 1))
       (signals-p 'invalid-checksum-error 'gzip (damaged *hello-gzip* 25 1))))

(defun test/deflate-distance-too-far-back ()
  "A match at the start of the data, before any octet to copy."
  (signals-p 'distance-too-far-back-error 'deflate (octets '(219 72 205 201 201 231 2 0))))

(defun test/deflate-stored-block-nlen ()
  "NLEN must be the one's complement of LEN."
  (and (decodes-p 'deflate (octets '(1 6 0 249 255 104 101 108 108 111 10)))
       (signals-p 'invalid-stored-block-length-error 'deflate
                  (octets '(1 6 0 248 255 104 101 108 108 111 10)))))

(defparameter *damage-tests*
  '(test/bzip2-damaged-bytes
    test/bzip2-bad-block-crc
    test/bzip2-randomized-block
    test/bzip2-truncated
    test/gzip-extra-field
    test/gzip-bad-method
    test/gzip-bad-isize
    test/deflate-distance-too-far-back
    test/deflate-stored-block-nlen))

(defun run-damage-tests ()
  (let ((all-ok t))
    (dolist (test *damage-tests* all-ok)
      (let ((result (funcall test)))
        (format t "; ~A ~:[FAILED~;PASSED~]~%" (symbol-name test) result)
        (unless result
          (setf all-ok nil))))))
