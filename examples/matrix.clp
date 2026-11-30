; examples/matrix.clp -- matrices of 4 rows and 4 columns for the 3D
; examples. A matrix is a multifield of 16 floats. The sequence is that of
; GLSL: the 4 values of the first column, then the second column. Thus
; vulkan-memory-write puts a matrix in a uniform buffer as it is.

(deffunction matrix-identity ()
  (create$ 1.0 0.0 0.0 0.0  0.0 1.0 0.0 0.0  0.0 0.0 1.0 0.0  0.0 0.0 0.0 1.0))

(deffunction matrix-multiply (?a ?b)
  "the matrix that does ?b first and then ?a"
  (bind ?result (create$))
  (loop-for-count (?column 0 3)
    (loop-for-count (?row 0 3)
      (bind ?sum 0.0)
      (loop-for-count (?k 0 3)
        (bind ?sum (+ ?sum (* (nth$ (+ (* ?k 4) ?row 1) ?a) (nth$ (+ (* ?column 4) ?k 1) ?b)))))
      (bind ?result (create$ ?result ?sum))))
  ?result)

(deffunction matrix-translate (?x ?y ?z)
  (create$ 1.0 0.0 0.0 0.0  0.0 1.0 0.0 0.0  0.0 0.0 1.0 0.0  (float ?x) (float ?y) (float ?z) 1.0))

(deffunction matrix-rotate-x (?angle)
  "a turn about the x axis; the angle is in radians"
  (bind ?c (cos ?angle))
  (bind ?s (sin ?angle))
  (create$ 1.0 0.0 0.0 0.0  0.0 ?c ?s 0.0  0.0 (- 0.0 ?s) ?c 0.0  0.0 0.0 0.0 1.0))

(deffunction matrix-rotate-y (?angle)
  "a turn about the y axis; the angle is in radians"
  (bind ?c (cos ?angle))
  (bind ?s (sin ?angle))
  (create$ ?c 0.0 (- 0.0 ?s) 0.0  0.0 1.0 0.0 0.0  ?s 0.0 ?c 0.0  0.0 0.0 0.0 1.0))

(deffunction matrix-perspective (?field ?aspect ?near ?far)
  "the projection of Vulkan: y points down on the screen, and the depth is from 0 to 1.
   ?field is the vertical angle of view in radians"
  (bind ?f (/ 1.0 (tan (/ ?field 2.0))))
  (create$ (/ ?f ?aspect) 0.0 0.0 0.0
           0.0 (- 0.0 ?f) 0.0 0.0
           0.0 0.0 (/ ?far (- ?near ?far)) -1.0
           0.0 0.0 (/ (* ?near ?far) (- ?near ?far)) 0.0))
