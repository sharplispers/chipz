;; running the tests requires
;;   - ASDF
;;   - the salza2 library (http://www.xach.com/lisp/salza2)
;;   - "bzip2" program (in PATH)
;; how to run the tests:
;;   - load this file, tests.lisp, into your lisp environment
;;   - create an empty directory, known hereafter as <test-files-dir>
;;   - put some files into the directory, their extension shall be "uncompressed"
;;   - compress the test files by running (chipz-tests:compress-test-files <test-files-dir>)
;;     you only need to do this once
;;   - execute (chipz-tests:run-all-tests <test-files-dir>)

(asdf:oos 'asdf:load-op "chipz")
(asdf:oos 'asdf:load-op "salza2")

(defpackage :chipz-tests
  (:use :cl :chipz)
  (:export #:run-all-tests #:compress-test-files))

(in-package :chipz-tests)

(defun test/whole-file (format compressed-pathname original-pathname)
  (with-open-file (compressed-stream compressed-pathname :direction :input
                                     :element-type '(unsigned-byte 8))
    (with-open-file (stream original-pathname :direction :input
                            :element-type '(unsigned-byte 8))
      (let ((compressed-input (make-array (file-length compressed-stream)
                                          :element-type '(unsigned-byte 8)))
            (output (make-array (file-length stream)
                                :element-type '(unsigned-byte 8)))
            (original (make-array (file-length stream)
                                  :element-type '(unsigned-byte 8)))
            (zstream (make-dstate format)))
        (let ((compressed-bytes (read-sequence compressed-input compressed-stream)))
          (read-sequence original stream)
          (multiple-value-bind (bytes-read bytes-output)
              (decompress output zstream compressed-input :input-end compressed-bytes)
            (and (= bytes-read compressed-bytes)
                 (= bytes-output (length original))
                 (not (mismatch output original :end1 bytes-output
                                :end2 bytes-output)))))))))

(defun test/whole-file-cons (format compressed-pathname original-pathname)
  (with-open-file (compressed-stream compressed-pathname :direction :input
                                     :element-type '(unsigned-byte 8))
    (with-open-file (stream original-pathname :direction :input
                            :element-type '(unsigned-byte 8))
      (let ((compressed-input (make-array (file-length compressed-stream)
                                          :element-type '(unsigned-byte 8)))
            (original (make-array (file-length stream)
                                  :element-type '(unsigned-byte 8))))
        (read-sequence compressed-input compressed-stream)
        (let ((output (decompress nil format compressed-input)))
          (read-sequence original stream)
          (and (= (length original) (length output))
               (not (mismatch output original))))))))

(defun test/incremental-file (format compressed-pathname original-pathname)
  (with-open-file (compressed-stream compressed-pathname :direction :input
                                     :element-type '(unsigned-byte 8))
    (with-open-file (stream original-pathname :direction :input
                            :element-type '(unsigned-byte 8))
      (let ((compressed-input (make-array (file-length compressed-stream)
                                          :element-type '(unsigned-byte 8)))
            (output (make-array (file-length stream)
                                :element-type '(unsigned-byte 8)))
            (original (make-array (file-length stream)
                                  :element-type '(unsigned-byte 8)))
            (zstream (make-dstate format)))
        (read-sequence original stream)
        (let ((compressed-bytes (read-sequence compressed-input compressed-stream))
              (input-index 0)
              (output-index 0))
          (loop
             (multiple-value-bind (bytes-read bytes-output)
                 (decompress output zstream compressed-input
                             :input-start input-index
                             :input-end compressed-bytes
                             :output-start output-index
                             :output-end (1+ output-index))
               (when (zerop bytes-output) (return))
               (let ((ouch (mismatch original output
                                     :start1 output-index :start2 output-index
                                     :end1 (1+ output-index) :end2 (1+ output-index))))
                 (when ouch
                   (return nil)))
               (incf input-index bytes-read)
               (incf output-index)))
          (and (= input-index compressed-bytes))
               (= output-index (length original))
               (not (mismatch output original :end1 output-index
                              :end2 output-index)))))))

#+chipz-gray-streams
(defun test/gray-stream-read-sequence (format compressed-pathname original-pathname)
  (with-open-file (compressed-stream compressed-pathname :direction :input
                                     :element-type '(unsigned-byte 8))
    (with-open-file (stream original-pathname :direction :input
                            :element-type '(unsigned-byte 8))
      (let ((zstream (make-decompressing-stream format compressed-stream))
            (output (make-array (file-length stream)
                                :element-type '(unsigned-byte 8)))
            (original (make-array (file-length stream)
                                  :element-type '(unsigned-byte 8))))
        (read-sequence output zstream)
        (read-sequence original stream)
        (not (mismatch output original))))))

;;; Octets after the end of the compressed data must not hang a read:
;;; READ-SEQUENCE and READ-BYTE stop at the end of the data.
#+chipz-gray-streams
(defun test/gray-stream-trailing-data (format compressed-pathname original-pathname)
  (let ((trailing-pathname (make-pathname :type "trailing"
                                          :defaults compressed-pathname)))
    (with-open-file (in compressed-pathname :direction :input
                                            :element-type '(unsigned-byte 8))
      (with-open-file (out trailing-pathname :direction :output
                                             :element-type '(unsigned-byte 8)
                                             :if-exists :supersede)
        (let ((compressed (make-array (file-length in)
                                      :element-type '(unsigned-byte 8))))
          (read-sequence compressed in)
          (write-sequence compressed out)
          (write-sequence (make-array 8 :element-type '(unsigned-byte 8)
                                        :initial-element 42)
                          out))))
    (unwind-protect
         (with-open-file (stream original-pathname :direction :input
                                 :element-type '(unsigned-byte 8))
           (let* ((original (make-array (file-length stream)
                                        :element-type '(unsigned-byte 8)))
                  (output (make-array (+ (length original) 10)
                                      :element-type '(unsigned-byte 8))))
             (read-sequence original stream)
             (and (with-open-file (compressed-stream trailing-pathname
                                                     :direction :input
                                                     :element-type '(unsigned-byte 8))
                    (let* ((zstream (make-decompressing-stream format compressed-stream))
                           (n (read-sequence output zstream)))
                      (and (= n (length original))
                           (not (mismatch output original :end1 n)))))
                  (with-open-file (compressed-stream trailing-pathname
                                                     :direction :input
                                                     :element-type '(unsigned-byte 8))
                    (let ((zstream (make-decompressing-stream format compressed-stream)))
                      (not (mismatch (loop for byte = (read-byte zstream nil nil)
                                           while byte collect byte)
                                     original)))))))
      (delete-file trailing-pathname))))

#+chipz-gray-streams
(defun test/gray-stream-read-byte (format compressed-pathname original-pathname)
  (with-open-file (compressed-stream compressed-pathname :direction :input
                                     :element-type '(unsigned-byte 8))
    (with-open-file (stream original-pathname :direction :input
                            :element-type '(unsigned-byte 8))
      (let ((zstream (make-decompressing-stream format compressed-stream))
            (output (make-array (file-length stream)
                                :element-type '(unsigned-byte 8)))
            (original (make-array (file-length stream)
                                  :element-type '(unsigned-byte 8))))
        (loop for i from 0 below (file-length stream) do
          (progn
            (setf (aref output i) (read-byte zstream))
            (setf (aref original i) (read-byte stream))))
        (not (mismatch output original))))))

;;; A source that sends a gzip stream in two sync-flushed blocks, as a
;;; server pushing events does, and pauses after the first.  The pause is
;;; simulated: a read past the first block records that the reader would
;;; have waited, then gets the second block.

#+chipz-gray-streams
(progn
  (defparameter *paced-blocks*
    (list
     ;; gzip of "data: one" LF LF, then Z_SYNC_FLUSH
     (coerce '(31 139 8 0 0 0 0 0 2 19 74 73 44 73 180 82 200 207 75 229 226
               2 0 0 0 255 255)
             '(vector (unsigned-byte 8)))
     ;; "data: two" LF LF, then Z_FINISH
     (coerce '(75 1 51 75 202 243 185 184 0 162 13 74 63 22 0 0 0)
             '(vector (unsigned-byte 8)))))

  (defparameter *paced-text*
    (format nil "data: one~%~%data: two~%~%"))

  (defclass paced-source (#.chipz::*binary-input-stream-class*)
    ((octets :initform (first *paced-blocks*) :accessor paced-octets)
     (index :initform 0 :accessor paced-index)
     (pending :initform (rest *paced-blocks*) :accessor paced-pending)
     (waited :initform nil :accessor paced-waited)))

  (defmethod stream-element-type ((stream paced-source))
    '(unsigned-byte 8))

  (defun release-next-block (stream)
    (setf (paced-octets stream)
          (concatenate '(vector (unsigned-byte 8))
                       (paced-octets stream) (pop (paced-pending stream)))))

  (defmethod #.chipz::*stream-read-byte-function* ((stream paced-source))
    (when (and (= (paced-index stream) (length (paced-octets stream)))
               (paced-pending stream))
      (setf (paced-waited stream) t)
      (release-next-block stream))
    (if (< (paced-index stream) (length (paced-octets stream)))
        (prog1 (aref (paced-octets stream) (paced-index stream))
          (incf (paced-index stream)))
        :eof))

  ;; The same source with LISTEN, as sockets and pipes have.
  (defclass listening-paced-source (paced-source) ())
  (defclass broken-listen-source (paced-source) ())

  (macrolet ((define-listen (class &body body)
               (when chipz::*stream-listen-function*
                 `(defmethod ,chipz::*stream-listen-function* ((stream ,class))
                    ,@body))))
    (define-listen listening-paced-source
        (< (paced-index stream) (length (paced-octets stream))))
    ;; A source whose LISTEN signals an error, as the default method of
    ;; some implementations does on a binary stream.
    (define-listen broken-listen-source
        (error "LISTEN does not work on ~S" stream)))

  (defun octets-string (octets)
    (map 'string #'code-char octets))

  (defun read-rest (stream)
    (octets-string (loop for byte = (read-byte stream nil nil)
                         while byte collect byte)))

  (defun test/stream-first-block-read-byte ()
    "The first event decodes with READ-BYTE before the source pauses."
    (let* ((source (make-instance 'listening-paced-source))
           (zstream (make-decompressing-stream 'gzip source))
           (first (octets-string (loop repeat 11 collect (read-byte zstream)))))
      (and (string= first (subseq *paced-text* 0 11))
           (not (paced-waited source))
           (string= (read-rest zstream) (subseq *paced-text* 11))
           (paced-waited source))))

  (defun test/stream-first-block-read-sequence ()
    "Same with READ-SEQUENCE of the first event's length."
    (let* ((source (make-instance 'listening-paced-source))
           (zstream (make-decompressing-stream 'gzip source))
           (buffer (make-array 11 :element-type '(unsigned-byte 8))))
      (and (= 11 (read-sequence buffer zstream))
           (string= (octets-string buffer) (subseq *paced-text* 0 11))
           (not (paced-waited source))
           (string= (read-rest zstream) (subseq *paced-text* 11)))))

  (defun test/stream-listen ()
    "LISTEN on the decompressing stream is true while decoded octets are
there and false when the source has nothing ready, without waiting."
    (let* ((source (make-instance 'listening-paced-source))
           (zstream (make-decompressing-stream 'gzip source)))
      (and (listen zstream)
           (progn (loop repeat 11 do (read-byte zstream)) t)
           (not (listen zstream))
           (not (paced-waited source))
           (progn (release-next-block source) (listen zstream))
           (string= (read-rest zstream) (subseq *paced-text* 11)))))

  (defun test/stream-source-without-listen ()
    "A Gray stream on which LISTEN does not work is read with
READ-SEQUENCE, as before: the whole text decodes."
    (flet ((decodes (class)
             (let* ((source (make-instance class))
                    (zstream (make-decompressing-stream 'gzip source)))
               (string= (read-rest zstream) *paced-text*))))
      (and (decodes 'paced-source)
           (decodes 'broken-listen-source)))))

(defparameter *stream-tests*
  (append
   ;; These need a LISTEN method on the source.
   #+chipz-gray-streams
   (when chipz::*stream-listen-function*
     (list 'test/stream-first-block-read-byte
           'test/stream-first-block-read-sequence
           'test/stream-listen))
   #+chipz-gray-streams
   (list 'test/stream-source-without-listen)))

(defparameter *default-test-files-dir*
   (make-pathname
     :directory (append (pathname-directory *LOAD-TRUENAME*) '("test-files"))
     :device (pathname-device *LOAD-TRUENAME*)
     :host (pathname-host *LOAD-TRUENAME*)))

(defparameter *test-functions*
  (list 'test/whole-file
        'test/whole-file-cons
        'test/incremental-file
        #+chipz-gray-streams 'test/gray-stream-read-sequence
        #+chipz-gray-streams 'test/gray-stream-read-byte
        #+chipz-gray-streams 'test/gray-stream-trailing-data))

(defparameter *formats*
  '(gzip zlib deflate bzip2))

(defmacro dolist/every ((var list-form) &body body)
  (let ((all-ok (gensym)))
    `(reduce
       (lambda (,all-ok ,var) (and (progn ,@body) ,all-ok))
       ,list-form :initial-value t)))

(defun test/end-of-block-at-end-of-input ()
  "A deflate stream whose end-of-block code is shorter than the longest code
of its table and ends on the last input byte (issue #3) decompresses, in one
call and fed one byte at a time."
  (let* ((data (coerce #(161 16 164 216 206 26 13 97 172 65 152 52 116 77 19 10)
                       '(simple-array (unsigned-byte 8) (*))))
         (compressed (salza2:compress-data data 'salza2:deflate-compressor)))
    (and (equalp data (decompress nil 'deflate compressed))
         (let ((state (make-dstate 'deflate))
               (output (make-array (length data) :element-type '(unsigned-byte 8)))
               (out 0))
           (dotimes (i (length compressed))
             (multiple-value-bind (read written)
                 (decompress output state compressed :input-start i :input-end (1+ i)
                                                     :output-start out)
               (declare (ignore read))
               (setf out (+ out written))))
           (and (= out (length data)) (equalp data output))))))

(defun test/dynamic-table-at-end-of-input ()
  "A deflate stream that is one short dynamic block, so that its code length
table ends within the last input bytes, decompresses (to no data), in one
call and fed one byte at a time."
  (let ((compressed (coerce #(#x0d #xc0 #x01 #x09 #x00 #x00 #x00 #x80
                              #xa0 #xad #xfe #x3f #x51 #x06)
                            '(simple-array (unsigned-byte 8) (*)))))
    (and (zerop (length (decompress nil 'deflate compressed)))
         (let ((state (make-dstate 'deflate))
               (output (make-array 1 :element-type '(unsigned-byte 8)))
               (out 0))
           (dotimes (i (length compressed))
             (multiple-value-bind (read written)
                 (decompress output state compressed :input-start i :input-end (1+ i))
               (declare (ignore read))
               (setf out (+ out written))))
           (and (zerop out) (finish-dstate state))))))

;;; A code that is not in the Huffman table must signal an error while input
;;; remains; waiting for more input here made the stream read forever.
#+chipz-gray-streams
(defun test/gray-stream-unassigned-code (test-files-dir)
  (let ((pathname (make-pathname :name "unassigned-code" :type "zlib"
                                 :defaults test-files-dir)))
    (ensure-directories-exist pathname)
    (with-open-file (out pathname :direction :output
                                  :element-type '(unsigned-byte 8)
                                  :if-exists :supersede)
      (write-sequence #(#x78 #xda #x04 #x04 #x00 #x00 #x52 #x00 #x52) out))
    (unwind-protect
         (with-open-file (in pathname :direction :input
                                      :element-type '(unsigned-byte 8))
           (handler-case
               (let ((zstream (make-decompressing-stream 'zlib in)))
                 (read-byte zstream nil :eof)
                 nil)
             (inflate-error () t)))
      (delete-file pathname))))

(defun run-all-tests (&optional (test-files-dir *default-test-files-dir*))
  (format t "; TEST/END-OF-BLOCK-AT-END-OF-INPUT~%")
  (assert (test/end-of-block-at-end-of-input))
  (format t "; TEST/DYNAMIC-TABLE-AT-END-OF-INPUT~%")
  (assert (test/dynamic-table-at-end-of-input))
  #+chipz-gray-streams
  (format t "; TEST/GRAY-STREAM-UNASSIGNED-CODE~%")
  #+chipz-gray-streams
  (assert (test/gray-stream-unassigned-code test-files-dir))
  (labels ((run-test (testfun format uncompressed-file)
             (let ((compressed (make-pathname :type (symbol-name format)
                                              :defaults uncompressed-file)))
               (format t "; ~A ~A~%" (symbol-name testfun) compressed)
               (with-simple-restart (skip-test "skip ~A ~A" (symbol-name testfun) compressed)
                 (assert (probe-file compressed))
                 (let* ((begin  (get-internal-run-time))
                        (result (funcall testfun format compressed uncompressed-file))
                        (end    (get-internal-run-time))
                        (secs   (/ (- end begin) internal-time-units-per-second)))
                   (if result
                     (format t "; PASSED (~4$ seconds)~%" secs)
                     (format t "; FAILED (~4$ seconds) ~A~%" secs result))
                   result)))))
    (let* ((uncompressed (make-pathname :name :wild :type "uncompressed"
                                        :defaults test-files-dir))
           (stream-tests-ok
             (dolist/every (testfun *stream-tests*)
               (format t "; ~A~%" (symbol-name testfun))
               (let ((result (funcall testfun)))
                 (format t "; ~:[FAILED~;PASSED~]~%" result)
                 result))))
      (and (dolist/every (testfun *test-functions*)
             (dolist/every (format *formats*)
               (dolist/every (file (directory uncompressed))
                 (run-test testfun format file))))
           stream-tests-ok))))

(defun run-salza2 (compressor-class input-file output-file)
  (with-open-file (in-stream input-file :element-type '(unsigned-byte 8))
    (with-open-file (out-stream output-file :element-type '(unsigned-byte 8)
                                            :direction :output
                                            :if-exists :supersede)
      (let ((buffer (make-array 100000 :element-type '(unsigned-byte 8)))
            (callback (salza2:make-stream-output-callback out-stream)))
        (salza2:with-compressor (comp compressor-class :callback callback)
          (loop
            (let ((bytes-read (read-sequence buffer in-stream)))
              (if (zerop bytes-read)
                (return)
                (salza2:compress-octet-vector buffer comp :end bytes-read)))))))))

(defun run-external (output-file executable &rest args)
  #+lispworks
  (system:run-shell-command     ;; cmd        argv[0]    argv[1..]
    (map 'vector #'identity (list* executable executable args))
    :output output-file :if-output-exists :supersede)
  #+sbcl
  (sb-ext:run-program
    executable args :search t :output output-file :if-output-exists :supersede)
  #+openmcl
  (ccl:run-program
    executable args :output output-file :if-output-exists :supersede)
  #+cmu
  (extensions:run-program
    executable args :output output-file :if-output-exists :supersede)
  #+clisp
  (ext:run-program
   executable :arguments args :output output-file :if-output-exists :overwrite)
  #+ecl
  (ext:run-program
   executable args :output output-file :if-output-exists :supersede)
  #+clasp
  (ext:system (concatenate 'string executable " "
                           (with-output-to-string (stream)
                             (dolist (x args)
                               (princ x stream)(princ " " stream)))
                           " >" (namestring output-file)))
  #+miser
  (miser-sys:run-program (list* executable args)
                         :output output-file :if-output-exists :supersede)
  #+abcl
  (sys:run-program executable args
                   :output output-file :if-output-exists :supersede)
  #+dotcl
  (dotcl:process-wait
   (dotcl:launch-process executable args :input nil :error nil
                         :output output-file :if-output-exists :supersede))
  #-(or lispworks sbcl openmcl cmu clisp ecl clasp miser abcl dotcl)
  (error "run-external is not supported for this lisp implementation"))

(defun compress-test-files (&optional (test-files-dir *default-test-files-dir*))
  (let ((uncompressed (make-pathname :name :wild :type "uncompressed"
                                     :defaults test-files-dir)))
    (dolist (input (directory uncompressed))
      (format t "; compressing ~A~%" input)
      (dolist (format *formats*)
        (let ((output (make-pathname :type (symbol-name format) :defaults input)))
          (ecase format
             (deflate (run-salza2 'salza2:deflate-compressor input output))
             (zlib    (run-salza2 'salza2:zlib-compressor input output))
             (gzip    (run-salza2 'salza2:gzip-compressor input output))
             (bzip2   (run-external output "bzip2" "-c" (namestring input)))))))))
