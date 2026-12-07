#File: distortion.tcl
#
#Distortion analyser engine (CGM-101): harmonic distortion by synchronous averaging over many
#captures, after the method of DiAna (a sound-card distortion analyser).  Pure Tcl, no Tk, so it
#can be tested offline (tools/test-distortion.tcl).
#
#Why averaging works: random noise in one harmonic's measurement falls by sqrt(N) when N captures
#are averaged as complex values, while distortion, which is locked in phase to the fundamental,
#stays.  DiAna averages the samples of whole periods because its sound card samples in step with
#its own generator.  The CGM-101's generator and scope run on separate clocks (3.8% and 1.8% off
#nominal on the tested unit), so the periods don't fit the record.  Here each capture is measured
#on its own instead (frequency, then each harmonic's complex amplitude), and the harmonics are
#averaged after rotating them to the fundamental's phase.
#
#Per capture (dist::analyse):
# 1. Frequency: counted from the level crossings (with hysteresis), then refined to the maximum of
#    the windowed fundamental (golden section search, within 0.3 bin).
# 2. Harmonics k = 1..K: complex amplitude c_k at exactly k times the frequency, from the record
#    times a 4-term Blackman-Harris window (sidelobes -92 dB), computed with the Goertzel
#    recurrence.  The record is then x(n) ~ dc + sum Re(c_k exp(i k w n)).
# 3. Alignment: c_k * exp(-i k phi1), phi1 = arg(c_1), is the same in every capture whatever the
#    moment the capture started.
# 4. THD+N: the record minus the fitted dc and harmonics, rms, against the fundamental's rms.
# 5. Residual: the same difference folded onto one period of the fundamental (dist::foldBins
#    bins), for viewing the distortion's shape.
#
#Accumulated over captures (dist::add, dist::results): the complex mean of each aligned harmonic
#and its standard error, the mean power, THD from the harmonics that stand out of that error
#(dist::margin), each with its expected noise power taken off, the mean THD+N, and the mean
#residual period.
#
#Two channels (dist::analysePair, dist::addPair): A at a device's input, B at its output.  Both are
#measured at A's frequency and aligned to A's fundamental.  The device's own harmonic k is then
#B_k - G_k A_k: the part of B that the source's harmonic A_k doesn't explain.  G_k is the device's
#gain at k times the frequency, by default from the fundamental (G_1 = B_1/A_1) as a flat gain with
#a pure delay: G_k = |G_1| exp(i k arg G_1); with -invert, an inverting device: G_k = -|G_1|
#exp(i k arg(-G_1)).  A list of measured gains (e.g. from the network analyser) can be given instead.

namespace eval dist {
	variable pi [expr {acos(-1)}]
	#Harmonics measured, including the fundamental
	variable K 23
	#Residual bins per period
	variable foldBins 256
	#THD+N bandwidth in radians per sample ("" = up to half the sample rate).  The CGM-101 passes the
	#generator's step images (around 256 times its frequency, 230 kHz at 900 Hz), which alias into the
	#band at the slower rates; a sound-card analyser filters them out, so a band of e.g. 20 kHz
	#compares with it.  The band only removes what lies above it after sampling: images that alias
	#into the band stay.  Measured with the bare generator (h23 table, 901 Hz, 52 kS/s): THD+N -42 dB
	#without a band, -46 dB with 20 kHz, against about -57 dB for the scope's own noise: the images
	#near 512f, 768f ... alias into the band.  An RC low-pass of 30-50 kHz on the generator output
	#(or a device under test that filters) removes them; THD and the harmonics are not affected.
	variable band ""
	#A/D codes treated as clipped (the CGM-101's samples are 0..2047)
	variable clipLow 1
	variable clipHigh 2046
	#Window cache
	variable winN 0
	variable win {}
	variable winSum 0.0
	#Accumulators: see dist::reset
	variable acc
}

# The 4-term Blackman-Harris window for N samples, cached
proc dist::window {N} {
	variable winN
	variable win
	variable winSum
	variable pi
	if {$N != $winN} {
		set win {}
		for {set n 0} {$n < $N} {incr n} {
			set t [expr {2*$pi*$n/$N}]
			lappend win [expr {0.35875 - 0.48829*cos($t) + 0.14128*cos(2*$t) - 0.01168*cos(3*$t)}]
		}
		set winSum [tcl::mathop::+ {*}$win]
		set winN $N
	}
	return $win
}

# The list 0..N-1, cached
proc dist::indices {N} {
	variable idxCache
	if {![info exists idxCache] || [llength $idxCache] != $N} {
		set idxCache {}
		for {set n 0} {$n < $N} {incr n} {lappend idxCache $n}
	}
	return $idxCache
}

# Sum of xw(n) exp(-i w n), n = 0..N-1, by the Goertzel recurrence: {re im}
proc dist::goertzel {xw w} {
	set c [expr {2*cos($w)}]
	set s1 0.0; set s2 0.0
	foreach v $xw {
		set s0 [expr {$v + $c*$s1 - $s2}]
		set s2 $s1; set s1 $s0
	}
	#y = s1 - exp(-iw) s2 = sum x(m) exp(iw(N-1-m)); times exp(-iw(N-1))
	set yr [expr {$s1 - cos($w)*$s2}]
	set yi [expr {sin($w)*$s2}]
	set N [llength $xw]
	set a [expr {-$w*($N-1)}]
	list [expr {$yr*cos($a) - $yi*sin($a)}] [expr {$yr*sin($a) + $yi*cos($a)}]
}

# The complex amplitude c (x ~ Re(c exp(iwn))) at w from the windowed record xw
proc dist::amplitude {xw w} {
	variable winSum
	lassign [goertzel $xw $w] re im
	#x = (c e^{iwn} + conj(c) e^{-iwn})/2, so sum g x e^{-iwn} = c winSum/2 (the conj(c) term is
	#at -2w, where the window has no response left)
	list [expr {2*$re/$winSum}] [expr {2*$im/$winSum}]
}

# The frequency (radians per sample) from the level crossings: rising crossings of the mean, counted
# only after the record went below mean - 10% of the amplitude.  "" with fewer than 3 crossings
# (about 2 periods; dist::analyse wants at least 4 periods anyway).
proc dist::crossingW {x} {
	variable pi
	set N [llength $x]
	set mean [expr {[tcl::mathop::+ {*}$x]/double($N)}]
	set lo [tcl::mathfunc::min {*}$x]; set hi [tcl::mathfunc::max {*}$x]
	set hyst [expr {0.1*($hi-$lo)/2.0}]
	set armed 0; set first ""; set last ""; set count 0
	set prev [expr {[lindex $x 0]-$mean}]
	for {set n 1} {$n < $N} {incr n} {
		set v [expr {[lindex $x $n]-$mean}]
		if {$v < -$hyst} {set armed 1}
		if {$armed && $prev < 0 && $v >= 0} {
			set t [expr {$n-1 + $prev/($prev-$v)}]
			if {$first eq ""} {set first $t} else {set last $t; incr count}
			set armed 0
		}
		set prev $v
	}
	if {$count < 2} {return ""}
	expr {2*$pi*$count/($last-$first)}
}

# The frequency (radians per sample) where the windowed fundamental is largest, within 0.3 bin of
# w0 (golden section search)
proc dist::refineW {xw w0} {
	variable pi
	set N [llength $xw]
	set bin [expr {2*$pi/$N}]
	set a [expr {$w0-0.3*$bin}]; set b [expr {$w0+0.3*$bin}]
	set g [expr {(sqrt(5)-1)/2}]
	set c [expr {$b-$g*($b-$a)}]; set d [expr {$a+$g*($b-$a)}]
	lassign [goertzel $xw $c] r i; set fc [expr {$r*$r+$i*$i}]
	lassign [goertzel $xw $d] r i; set fd [expr {$r*$r+$i*$i}]
	for {set it 0} {$it < 28} {incr it} {
		if {$fc > $fd} {
			set b $d; set d $c; set fd $fc
			set c [expr {$b-$g*($b-$a)}]
			lassign [goertzel $xw $c] r i; set fc [expr {$r*$r+$i*$i}]
		} else {
			set a $c; set c $d; set fc $fd
			set d [expr {$a+$g*($b-$a)}]
			lassign [goertzel $xw $d] r i; set fd [expr {$r*$r+$i*$i}]
		}
	}
	expr {($a+$b)/2.0}
}

# Measures one record x (A/D codes) at w (radians per sample; "" = find it): a dict with
#   w      radians per sample
#   dc     the mean level
#   c      {re im} for k = 1..K (unaligned)
#   a      {re im} for k = 1..K aligned to the fundamental (a_1 real, = |c_1|)
#   thdn   THD+N: rms of the record minus dc and the fundamental, over the fundamental's rms; with
#          dist::band set, only the part of that residual's spectrum up to the band
#   noise  the same with all K harmonics taken off as well (noise and harmonics above K)
#   fold   the THD+N residual (record minus dc and fundamental) summed per bin of the fundamental's
#          phase, and the counts per bin
#   clipped 1 when a sample is at the A/D limits
#   band   the THD+N band used (radians per sample), "" when none: dist::band is ignored when it
#          would leave out the second harmonic
# or an error when the record has fewer than 4 periods or no harmonic below Nyquist.
#
#Fewer than 4 periods: dc, the fundamental and its mirror at -w then lie within the window's main
#lobe (4 bins either side) and pull on each other; THD+N, noise and the harmonics come out wrong by
#up to 15 dB, depending on the start phase, and averaging doesn't remove it.
proc dist::analyse {x {w ""}} {
	variable K
	variable pi
	variable foldBins
	variable clipLow
	variable clipHigh
	set N [llength $x]
	set win [window $N]
	variable winSum
	#The mean first: left in, the large dc level leaks into the fundamental and moves its peak
	set dc [expr {[tcl::mathop::+ {*}[lmap v $x g $win {expr {$v*$g}}]]/$winSum}]
	set xd [lmap v $x {expr {$v - $dc}}]
	set xw [lmap v $xd g $win {expr {$v*$g}}]
	if {$w eq ""} {
		set w0 [crossingW $x]
		if {$w0 eq ""} {error "fewer than 4 periods in the record"}
		set w [refineW $xw $w0]
	}
	if {$w*$N/(2*$pi) < 4} {error "fewer than 4 periods in the record"}
	set Kmax [kmax $w $N]
	if {$Kmax < 2} {error "no harmonic below half the sample rate"}
	set Kuse [expr {min($K, $Kmax)}]
	set idx [indices $N]
	#Pass 1: every harmonic from the windowed record
	set c {}
	for {set k 1} {$k <= $Kuse} {incr k} {lappend c [amplitude $xw [expr {$k*$w}]]}
	#Pass 2: each harmonic corrected by what the record minus all of pass 1 still has at its
	#frequency, so the large components no longer leak into the small ones through the window
	set r [lmap v $xd f [fitSum $c $w $idx 1 $Kuse $N] {expr {$v - $f}}]
	set rw [lmap v $r g $win {expr {$v*$g}}]
	set dc2 [expr {[tcl::mathop::+ {*}$rw]/$winSum}]
	set c2 {}
	set k 1
	foreach ck $c {
		lassign $ck re im
		lassign [amplitude $rw [expr {$k*$w}]] dr di
		lappend c2 [list [expr {$re+$dr}] [expr {$im+$di}]]
		incr k
	}
	set c $c2
	set dc [expr {$dc + $dc2}]
	lassign [lindex $c 0] r1 i1
	set amp1 [expr {hypot($r1,$i1)}]
	set phi [expr {atan2($i1,$r1)}]
	set a {}
	set k 1
	foreach ck $c {
		lassign $ck re im
		set t [expr {-$k*$phi}]
		lappend a [list [expr {$re*cos($t) - $im*sin($t)}] [expr {$re*sin($t) + $im*cos($t)}]]
		incr k
	}
	#THD+N residual: record minus dc and fundamental; noise: minus harmonics 2..K as well
	set e1 [lmap v $xd f [fitSum $c $w $idx 1 1 $N] {expr {$v - $f - $dc2}}]
	set eK [lmap v $e1 f [fitSum $c $w $idx 2 $Kuse $N] {expr {$v - $f}}]
	set s1 0.0; set sK 0.0
	foreach v $e1 u $eK {set s1 [expr {$s1 + $v*$v}]; set sK [expr {$sK + $u*$u}]}
	variable band
	set bandUsed [expr {($band ne "" && $band >= 2*$w) ? $band : ""}]
	if {$bandUsed ne ""} {
		set s1 [expr {[bandPower $e1 $bandUsed]*$N}]
		set sK [expr {[bandPower $eK $bandUsed]*$N}]
	}
	set clipped [expr {[tcl::mathfunc::min {*}$x] <= $clipLow || [tcl::mathfunc::max {*}$x] >= $clipHigh}]
	#Folded onto the fundamental's phase w n + phi
	set foldSum [lrepeat $foldBins 0.0]
	set foldCnt [lrepeat $foldBins 0]
	set scale [expr {$foldBins/(2*$pi)}]
	foreach v $e1 n $idx {
		set b [expr {int(floor(($w*$n + $phi)*$scale)) % $foldBins}]
		lset foldSum $b [expr {[lindex $foldSum $b] + $v}]
		lset foldCnt $b [expr {[lindex $foldCnt $b] + 1}]
	}
	set rms1 [expr {$amp1/sqrt(2)}]
	dict create w $w dc $dc c $c a $a thdn [expr {sqrt($s1/$N)/$rms1}] noise [expr {sqrt($sK/$N)/$rms1}] \
		fold [list $foldSum $foldCnt] clipped $clipped band $bandUsed
}

# The highest harmonic measured at w (radians per sample) in N samples: at least 2 bins below half
# the sample rate.  Closer to it, the harmonic's mirror image (at 2 pi - k w) falls in the window's
# main lobe and the measured level is wrong (0.2 bin away: 19 dB too low).
proc dist::kmax {w N} {
	variable pi
	expr {int(($pi - 2*2*$pi/$N)/$w)}
}

# The mean square of the part of e (N = 2^k samples) between 4 bins and wb radians per sample, from
# its windowed spectrum: for white noise sigma^2 wb/pi.  The lowest 4 bins (the window's main lobe
# around dc) are left out.
proc dist::bandPower {e wb} {
	package require math::fourier
	variable pi
	set N [llength $e]
	set win [window $N]
	set g2 0.0
	foreach g $win {set g2 [expr {$g2 + $g*$g}]}
	set spec [::math::fourier::dft [lmap v $e g $win {expr {$v*$g}}]]
	set kb [expr {min($N/2, int(floor($wb*$N/(2*$pi))))}]
	set p 0.0
	for {set k 4} {$k <= $kb} {incr k} {
		lassign [lindex $spec $k] re im
		set p [expr {$p + $re*$re + $im*$im}]
	}
	expr {2*$p/($N*$g2)}
}

# The sum of Re(c_k e^{ikwn}) for k = k1..k2 over n = 0..N-1 (c holds k = 1..)
proc dist::fitSum {c w idx k1 k2 N} {
	set fit [lrepeat $N 0.0]
	for {set k $k1} {$k <= $k2} {incr k} {
		lassign [lindex $c [expr {$k-1}]] re im
		set kw [expr {$k*$w}]
		set fit [lmap f $fit n $idx {expr {$f + $re*cos($kw*$n) - $im*sin($kw*$n)}}]
	}
	return $fit
}
# --- Accumulation over captures

proc dist::reset {} {
	variable acc
	array unset acc
	array set acc {n 0 clipped 0 sumW 0.0 sumW2 0.0 sumThdn 0.0 sumNoise 0.0 sumDc 0.0 K 0
		mode single fold {} foldCnt {}}
}

# Adds one analysed record (dist::analyse)
proc dist::add {m} {
	variable acc
	variable foldBins
	if {$acc(n) == 0} {
		set acc(K) [llength [dict get $m a]]
		for {set k 1} {$k <= $acc(K)} {incr k} {
			set acc(sr,$k) 0.0; set acc(si,$k) 0.0; set acc(s2,$k) 0.0
		}
		set acc(fold) [lrepeat $foldBins 0.0]; set acc(foldCnt) [lrepeat $foldBins 0]
	}
	#The number of harmonics depends on the frequency; keep the ones every capture has
	set Kc [llength [dict get $m a]]
	if {$Kc < $acc(K)} {set acc(K) $Kc}
	incr acc(n)
	if {[dict get $m clipped]} {incr acc(clipped)}
	set w [dict get $m w]
	set acc(sumW) [expr {$acc(sumW) + $w}]
	set acc(sumW2) [expr {$acc(sumW2) + $w*$w}]
	set acc(sumThdn) [expr {$acc(sumThdn) + [dict get $m thdn]}]
	set acc(sumNoise) [expr {$acc(sumNoise) + [dict get $m noise]}]
	set acc(sumDc) [expr {$acc(sumDc) + [dict get $m dc]}]
	set k 1
	foreach ak [dict get $m a] {
		if {$k > $acc(K)} break
		lassign $ak re im
		set acc(sr,$k) [expr {$acc(sr,$k) + $re}]
		set acc(si,$k) [expr {$acc(si,$k) + $im}]
		set acc(s2,$k) [expr {$acc(s2,$k) + $re*$re + $im*$im}]
		incr k
	}
	lassign [dict get $m fold] fs fc
	set acc(fold) [lmap a $acc(fold) b $fs {expr {$a+$b}}]
	set acc(foldCnt) [lmap a $acc(foldCnt) b $fc {expr {$a+$b}}]
}

# The averages so far: a dict with
#   n, clipped   captures added, and how many of them were clipped
#   w, wSd       mean frequency (radians per sample) and its standard deviation
#   amp1         fundamental amplitude (A/D codes, peak)
#   dc           mean level
#   h            per harmonic k = 2..K: {k levelDb noiseDb powerDb found} with
#                  levelDb  the averaged (coherent) level relative to the fundamental
#                  noiseDb  its standard error (the noise of the average)
#                  powerDb  the mean power (not averaged in phase: noise included) relative
#                  found    1 when the harmonic stands out of that noise (dist::margin); with one
#                           capture the noise is unknown and every harmonic counts
#   phase        per harmonic k = 2..K: its phase relative to the fundamental's (radians)
#   thd          THD (ratio) from the harmonics found, each with its expected noise power taken off
#   thdLimit     when none is found: the THD (ratio) the harmonics could have without standing out,
#                so THD < thdLimit; 0 otherwise
#   found        how many harmonics were found
#   thdn         mean THD+N (ratio): everything but dc and the fundamental
#   noise        mean of the same without harmonics 2..K (ratio)
#   residual     mean THD+N residual per bin of the fundamental's phase (A/D codes): the shape of
#                the distortion over one period, with the noise averaged down
proc dist::results {} {
	variable acc
	set n $acc(n)
	if {$n == 0} {error "no captures"}
	set w [expr {$acc(sumW)/$n}]
	set wSd [expr {$n > 1 ? sqrt(max(0.0, ($acc(sumW2) - $n*$w*$w)/($n-1))) : 0.0}]
	set m1 [expr {hypot($acc(sr,1)/$n, $acc(si,1)/$n)}]
	set margin [margin $n]
	set h {}; set phase {}
	set sum2 0.0; set limit2 0.0; set found 0
	for {set k 2} {$k <= $acc(K)} {incr k} {
		set mr [expr {$acc(sr,$k)/$n}]; set mi [expr {$acc(si,$k)/$n}]
		set mag2 [expr {$mr*$mr + $mi*$mi}]
		set pw [expr {$acc(s2,$k)/$n}]
		#variance of the mean of the complex values (sum of both parts' variances); unknown from
		#one capture, so then none is taken off
		set var [expr {$n > 1 ? max(0.0, ($pw - $mag2)*$n/($n-1))/$n : 0.0}]
		set isFound [expr {$n < 2 || $mag2 > $margin*$var}]
		lappend h [list $k [db [expr {sqrt($mag2)/$m1}]] [db [expr {sqrt($var)/$m1}]] [db [expr {sqrt($pw)/$m1}]] $isFound]
		lappend phase [expr {atan2($mi,$mr)}]
		if {$isFound} {
			set sum2 [expr {$sum2 + max(0.0, $mag2 - $var)}]
			incr found
		} else {
			set limit2 [expr {$limit2 + $margin*$var}]
		}
	}
	set residual [lmap s $acc(fold) c $acc(foldCnt) {expr {$c ? $s/$c : 0.0}}]
	dict create n $n clipped $acc(clipped) w $w wSd $wSd amp1 $m1 dc [expr {$acc(sumDc)/$n}] \
		h $h phase $phase thd [expr {sqrt($sum2)/$m1}] \
		thdLimit [expr {$found ? 0.0 : sqrt($limit2)/$m1}] found $found \
		thdn [expr {$acc(sumThdn)/$n}] noise [expr {$acc(sumNoise)/$n}] residual $residual
}

# How far (in power) the averaged level of a harmonic must be above the noise of the average for
# the harmonic to count, after n captures: noise alone passes once in 1000 times.  The noise is
# itself estimated from the same n captures, so few captures need a larger margin: 8.8 (9.4 dB)
# for 16, 7.3 (8.6 dB) for 64, towards ln(1000) = 6.9 (8.4 dB).  The same test as the FFT
# panel's High-Resolution THD (fft::hrLevels).  A fixed 6 dB let about 3% of noise-only harmonics
# through at 16 captures, and counting every harmonic's power less its noise made a pure sine read
# THD -80 dB with H2-H50 (all noise).
proc dist::margin {n} {
	if {$n < 2} {return 0.0}
	expr {($n-1)*(pow(1000.0, 1.0/($n-1)) - 1)}
}

proc dist::db {ratio} {
	if {$ratio <= 0} {return -999.0}
	expr {20*log10($ratio)}
}

# --- Two channels

# Measures A and B at A's frequency, both aligned to A's fundamental: {mA mB}
proc dist::analysePair {xA xB} {
	set mA [analyse $xA]
	set mB [analyse $xB [dict get $mA w]]
	#B's harmonics rotated by A's fundamental phase (analyse aligned them to B's own)
	lassign [lindex [dict get $mA c] 0] r i
	set phi [expr {atan2($i,$r)}]
	set aB {}
	set k 1
	foreach ck [dict get $mB c] {
		lassign $ck re im
		set t [expr {-$k*$phi}]
		lappend aB [list [expr {$re*cos($t) - $im*sin($t)}] [expr {$re*sin($t) + $im*cos($t)}]]
		incr k
	}
	dict set mB a $aB
	list $mA $mB
}

proc dist::resetPair {} {
	variable accPair
	array unset accPair
	set accPair(n) 0
}

# Adds a pair (dist::analysePair).  gains: "" (flat gain and pure delay from the fundamental),
# "invert" (the same for an inverting device), or a list of {re im} for k = 1..K
proc dist::addPair {pair {gains ""}} {
	variable accPair
	lassign $pair mA mB
	set aA [dict get $mA a]; set aB [dict get $mB a]
	set K [expr {min([llength $aA], [llength $aB])}]
	lassign [lindex $aB 0] br bi
	lassign [lindex $aA 0] ar ai
	#G_1 = B_1/A_1
	set d [expr {$ar*$ar + $ai*$ai}]
	set gr [expr {($br*$ar + $bi*$ai)/$d}]; set gi [expr {($bi*$ar - $br*$ai)/$d}]
	set gmag [expr {hypot($gr,$gi)}]
	if {$accPair(n) == 0} {
		set accPair(K) $K
		for {set k 1} {$k <= $K} {incr k} {
			foreach v {dr di d2 ar ai br bi} {set accPair($v,$k) 0.0}
		}
		set accPair(gr) 0.0; set accPair(gi) 0.0
	}
	if {$K < $accPair(K)} {set accPair(K) $K}
	incr accPair(n)
	set accPair(gr) [expr {$accPair(gr) + $gr}]; set accPair(gi) [expr {$accPair(gi) + $gi}]
	for {set k 1} {$k <= $accPair(K)} {incr k} {
		if {$gains eq "" || $gains eq "invert"} {
			set sign [expr {$gains eq "invert" ? -1.0 : 1.0}]
			set p [expr {$k*atan2($sign*$gi, $sign*$gr)}]
			set Gr [expr {$sign*$gmag*cos($p)}]; set Gi [expr {$sign*$gmag*sin($p)}]
		} else {
			lassign [lindex $gains [expr {$k-1}]] Gr Gi
		}
		lassign [lindex $aA [expr {$k-1}]] xr xi
		lassign [lindex $aB [expr {$k-1}]] yr yi
		#device's own: B_k - G_k A_k
		set dr [expr {$yr - ($Gr*$xr - $Gi*$xi)}]
		set di [expr {$yi - ($Gr*$xi + $Gi*$xr)}]
		set accPair(dr,$k) [expr {$accPair(dr,$k) + $dr}]
		set accPair(di,$k) [expr {$accPair(di,$k) + $di}]
		set accPair(d2,$k) [expr {$accPair(d2,$k) + $dr*$dr + $di*$di}]
		foreach {v val} [list ar $xr ai $xi br $yr bi $yi] {set accPair($v,$k) [expr {$accPair($v,$k) + $val}]}
	}
}

# The device's own harmonics relative to B's fundamental: a dict with n, gain {re im} (B_1/A_1),
# h {k levelDb noiseDb found} for k = 2..K, thd, thdLimit and found as in dist::results, and
# source: A's harmonics {k levelDb} relative to A's fundamental
proc dist::resultsPair {} {
	variable accPair
	set n $accPair(n)
	if {$n == 0} {error "no captures"}
	set b1 [expr {hypot($accPair(br,1)/$n, $accPair(bi,1)/$n)}]
	set a1 [expr {hypot($accPair(ar,1)/$n, $accPair(ai,1)/$n)}]
	set margin [margin $n]
	set h {}; set src {}; set sum2 0.0; set limit2 0.0; set found 0
	for {set k 2} {$k <= $accPair(K)} {incr k} {
		set mr [expr {$accPair(dr,$k)/$n}]; set mi [expr {$accPair(di,$k)/$n}]
		set mag2 [expr {$mr*$mr + $mi*$mi}]
		set pw [expr {$accPair(d2,$k)/$n}]
		set var [expr {$n > 1 ? max(0.0, ($pw - $mag2)*$n/($n-1))/$n : 0.0}]
		set isFound [expr {$n < 2 || $mag2 > $margin*$var}]
		lappend h [list $k [db [expr {sqrt($mag2)/$b1}]] [db [expr {sqrt($var)/$b1}]] $isFound]
		if {$isFound} {
			set sum2 [expr {$sum2 + max(0.0, $mag2 - $var)}]
			incr found
		} else {
			set limit2 [expr {$limit2 + $margin*$var}]
		}
		lappend src [list $k [db [expr {hypot($accPair(ar,$k)/$n, $accPair(ai,$k)/$n)/$a1}]]]
	}
	dict create n $n gain [list [expr {$accPair(gr)/$n}] [expr {$accPair(gi)/$n}]] \
		h $h thd [expr {sqrt($sum2)/$b1}] thdLimit [expr {$found ? 0.0 : sqrt($limit2)/$b1}] \
		found $found source $src
}

dist::reset
dist::resetPair
