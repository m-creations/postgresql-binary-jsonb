;;; SPDX-License-Identifier: PostgreSQL
;;; SPDX-FileCopyrightText: © 2026 m-creations GmbH
;;; Generates the corpus of test/verify.sql:
;;;   corpus.csv   id, JSON text, hex of the datum jaysimd serialises
;;;   mutants.csv  id, hex of a datum with one byte changed
;;; Run: sbcl --non-interactive --load gen-corpus.lisp [-- DIRECTORY]
;;; DIRECTORY may hold large JSON documents; ten of them are added.
;;; Needs jaysimd.

(ql:quickload "jaysimd/test" :silent t) ; for gen-json

(defparameter *texts*
  (append
   '("{}" "[]" "null" "true" "false" "\"scalar\"" "0" "-0" "1" "-1"
     "{\"a\":1}" "[1,2,3]" "[[]]" "{\"k\":{}}" "[{},[],null]"
     "{\"bb\":1,\"a\":2,\"ccc\":3,\"b\":4}"
     "{\"dup\":1,\"dup\":2,\"dup\":3}"
     "[0.30, 2.50, 1e2, 1E+2, 1e-2, 123.456, 0.000001234]"
     "[9999, 10000, 99999999, 100000000, 12345678901234567890123]"
     "[1e-100, 1.7976931348623157e308, 0.1, -0.1, 3.141592653589793]"
     "0.30" "12345678901234567890123456789012345678901234567890"
     "{\"\":1,\"héllo\":\"wörld\",\"emoji\":\"\\ud83d\\ude00\"}"
     "\"\\u0041\\n\\t\"")
   (list
    (format nil "{~{\"k~2,'0d\":~d~^,~}}"
            (loop for i below 40 append (list i i)))
    (format nil "[~{~d~^,~}]" (loop for i below 70 collect (* i 111)))
    (with-output-to-string (s)
      (dotimes (i 30) (write-string "{\"n\":[" s))
      (write-string "1" s)
      (dotimes (i 30) (write-string "]}" s))))))

(defun read-octets (path)
  (with-open-file (s path :element-type '(unsigned-byte 8))
    (let ((v (make-array (file-length s) :element-type '(unsigned-byte 8))))
      (read-sequence v s) v)))

(defun hex (octets)
  (with-output-to-string (s)
    (loop for b across octets do (format s "~2,'0x" b))))

(defun csv-quote (string)
  (with-output-to-string (s)
    (write-char #\" s)
    (loop for ch across string
          do (when (char= ch #\") (write-char #\" s))
             (write-char ch s))
    (write-char #\" s)))

(let* ((args (cdr (member "--" sb-ext:*posix-argv* :test #'equal)))
       (document-dir (first args))
       (here (directory-namestring *load-truename*))
       (parser (jaysimd:make-parser))
       (writer (jaysimd:make-json-writer))
       (id 0))
  (with-open-file (out (merge-pathnames "corpus.csv" here)
                       :direction :output :if-exists :supersede)
    (flet ((emit (text)
             (multiple-value-bind (buf end)
                 (jaysimd:serialize-jsonb
                  (jaysimd:parse-document text :parser parser)
                  :writer writer)
               (format out "~d,~a,~a~%" (incf id) (csv-quote text)
                       (hex (subseq buf 0 end))))))
      (dolist (text *texts*) (emit text))
      ;; random documents; serialize-jsonb refuses those with \u0000
      (let ((state (sb-ext:seed-random-state 5444)))
        (loop repeat 100
              do (handler-case
                     (emit (nth-value 0 (jaysimd/test::gen-json 4 state)))
                   (error () nil))))
      ;; ten large documents when a directory is given
      (when document-dir
        (loop for path in (subseq (directory
                                   (merge-pathnames "*.json" document-dir))
                                  0 10)
              do (emit (sb-ext:octets-to-string (read-octets path)
                                                :external-format :utf-8))))))
  ;; mutants: one datum with a single byte changed, 200 times
  (with-open-file (out (merge-pathnames "mutants.csv" here)
                       :direction :output :if-exists :supersede)
    (let* ((text "{\"a\":[1,2.50,\"str\",{\"k\":true,\"l\":null}],\"b\":0.30}")
           (bytes (jaysimd:serialize-jsonb
                   (jaysimd:parse-document text)))
           (state (sb-ext:seed-random-state 99)))
      (loop for m below 200
            do (let ((copy (copy-seq bytes))
                     (i (random (length bytes) state)))
                 (setf (aref copy i)
                       (logxor (aref copy i)
                               (1+ (random 255 state))))
                 (format out "~d,~a~%" (1+ m) (hex copy))))))
  (format t "corpus: ~d rows + 200 mutants~%" id))
(sb-ext:quit)
