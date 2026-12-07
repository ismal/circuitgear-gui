# sine-table.tcl - builds a 256-entry, 8-bit sine table for the CGM-101 generator whose rounding
# errors stay out of the low harmonics, for distortion (THD) measurements (Precise Sine in the GUI).
#
#   tclsh tools/sine-table.tcl K ?maxErr? ?steps? ?seed? ?outfile?
#
#   K        highest harmonic to keep clean (odd harmonics 3..K are minimised)
#   maxErr   how far a code may be from the ideal value, in codes (default 1)
#   steps    annealing steps (default 2000000; 0 gives the plainly rounded table)
#   seed     random seed (default 1)
#   outfile  table file, one value per line (Load Custom format); none: print only
#
# The table is half-wave symmetric (code[n+128] = 256 - code[n]), so the table itself adds no even
# harmonics.  Simulated annealing changes one code by 1 at a time and minimises the power of the odd
# harmonics 3..K; the rounding error that has to go somewhere goes to the harmonics above K, where
# the analyser's anti-alias filter removes it.  At an even-step frequency (a power-of-two frequency
# word, see wave::preciseSine) every table entry lasts equally long, so harmonic k of the output
# is the table's harmonic k (times the steps' sinc(k/256), the same for all low k).
#
# The figures printed are for an ideal converter.  The shipped tables (Example Waveforms/Mini/
# Precise Sine) are the best of seeds 1-3 with the defaults; sine-rounded.dat is K 127, steps 0.
lassign $argv K maxErr steps seed outfile
if {$K eq ""} {puts stderr "usage: tclsh sine-table.tcl K ?maxErr? ?steps? ?seed? ?outfile?"; exit 1}
if {$maxErr eq ""} {set maxErr 1}
if {$steps eq ""} {set steps 2000000}
if {$seed eq ""} {set seed 1}
expr {srand($seed)}
set N 256; set H 128; set pi [expr {acos(-1)}]
set A 127.0
set ideal {}; set code {}
for {set n 0} {$n < $H} {incr n} {
	set v [expr {$A*sin(2*$pi*$n/$N)}]
	lappend ideal $v; lappend code [expr {round($v)}]
}
set ks {}; for {set k 3} {$k <= min($K, 127)} {incr k 2} {lappend ks $k}
#Harmonic k of the error, from the first half only: the symmetric second half doubles the odd ones
foreach k $ks {
	for {set n 0} {$n < $H} {incr n} {
		set C($k,$n) [expr {2*cos(2*$pi*$k*$n/$N)}]
		set S($k,$n) [expr {-2*sin(2*$pi*$k*$n/$N)}]
	}
	set Er($k) 0.0; set Ei($k) 0.0
	for {set n 0} {$n < $H} {incr n} {
		set e [expr {[lindex $code $n] - [lindex $ideal $n]}]
		set Er($k) [expr {$Er($k) + $e*$C($k,$n)}]; set Ei($k) [expr {$Ei($k) + $e*$S($k,$n)}]
	}
}
set J 0.0
foreach k $ks {set J [expr {$J + $Er($k)**2 + $Ei($k)**2}]}
set best $J; set bestCode $code
#Geometric cooling from T0 to Tend
set T0 60.0; set Tend 0.002; set T $T0
for {set s 0} {$s < $steps} {incr s} {
	set n [expr {int(rand()*$H)}]
	set d [expr {rand() < 0.5 ? 1 : -1}]
	set c [expr {[lindex $code $n] + $d}]
	if {abs($c - [lindex $ideal $n]) > $maxErr || $c + 128 > 255 || $c + 128 < 1} continue
	set dJ 0.0
	foreach k $ks {
		set dJ [expr {$dJ + 2*$d*($Er($k)*$C($k,$n) + $Ei($k)*$S($k,$n)) + $C($k,$n)**2 + $S($k,$n)**2}]
	}
	if {$dJ < 0 || rand() < exp(-$dJ/$T)} {
		lset code $n $c
		foreach k $ks {
			set Er($k) [expr {$Er($k) + $d*$C($k,$n)}]; set Ei($k) [expr {$Ei($k) + $d*$S($k,$n)}]
		}
		set J [expr {$J + $dJ}]
		if {$J < $best} {set best $J; set bestCode $code}
	}
	set T [expr {$T0*pow($Tend/$T0, double($s)/$steps)}]
}
set tab {}
foreach c $bestCode {lappend tab [expr {128 + $c}]}
foreach c $bestCode {lappend tab [expr {128 - $c}]}
proc harm {tab k} {
	global N pi
	set re 0.0; set im 0.0
	for {set n 0} {$n < $N} {incr n} {
		set v [lindex $tab $n]
		set re [expr {$re + $v*cos(2*$pi*$k*$n/$N)}]; set im [expr {$im - $v*sin(2*$pi*$k*$n/$N)}]
	}
	expr {hypot($re,$im)}
}
set f [harm $tab 1]
set s 0.0; set tot 0.0; set worstOut -999.0
for {set k 2} {$k <= 127} {incr k} {
	set h [expr {[harm $tab $k]/$f}]
	if {$k <= $K} {set s [expr {$s + $h*$h}]} else {set worstOut [expr {max($worstOut, 20*log10(max($h,1e-12)))}]}
	set tot [expr {$tot + $h*$h}]
}
puts [format "K %3d, maxErr %s, seed %s: THD(2..%d) %6.1f dB, all harmonics 2..127 %6.1f dB, worst above K %6.1f dB" \
	$K $maxErr $seed $K [expr {10*log10(max($s,1e-24))}] [expr {10*log10($tot)}] $worstOut]
if {$outfile ne ""} {set fo [open $outfile w]; puts $fo [join $tab \n]; close $fo}
