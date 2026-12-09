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
# 1. Frequency: the largest peak of the windowed spectrum (FFT), then refined to the maximum of the
#    windowed fundamental (golden section search, within 0.6 bin).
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
#a pure delay: G_k = |G_1| exp(i k arg G_1); for an inverting device G_k = -|G_1| exp(i k
#arg(-G_1)); auto keeps both and chooses from the fundamental's phase, or near 90 degrees from the
#even harmonics (dist::resultsPair).  A list
#of measured gains (e.g. from the network analyser) can be given instead.
#
#The FFT panel's high-resolution THD (FFT.tcl) uses this engine too, with its own accumulators, so
#both measure the frequency, the harmonics, their significance and the circuit's polarity alike.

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

# The frequency (radians per sample) of the largest peak of the spectrum of xd (the record with its
# mean taken off), to the nearest FFT bin, and the half width (radians) within which the true peak
# lies: {w halfWidth}.  Searched from bin 2 to 2 bins below half the sample rate; a peak below 4
# bins is rejected by dist::analyse (fewer than 4 periods).  The FFT takes the first 2^k samples (all
# of them for the scope's 1024), with their own window.  Counting level crossings, as before, needed
# a hysteresis band clear of the noise: on a small, noisy signal the noise crossed the band near
# every zero crossing, the count came out several times too high, and the capture was measured at a
# wrong frequency or refused.  The spectrum's peak is found as long as the fundamental stands out of
# the noise in the whole record (30 dB more processing gain than one sample).
proc dist::peakW {xd} {
	package require math::fourier
	variable pi
	set N [llength $xd]
	set M 1
	while {2*$M <= $N} {set M [expr {2*$M}]}
	set xs [lrange $xd 0 [expr {$M-1}]]
	set mean [expr {[tcl::mathop::+ {*}$xs]/double($M)}]
	set wm {}
	for {set n 0} {$n < $M} {incr n} {
		set t [expr {2*$pi*$n/$M}]
		lappend wm [expr {([lindex $xs $n]-$mean)*(0.35875 - 0.48829*cos($t) + 0.14128*cos(2*$t) - 0.01168*cos(3*$t))}]
	}
	set best -1.0; set peak 0
	set k 0
	foreach bin [lrange [::math::fourier::dft $wm] 0 [expr {$M/2-2}]] {
		if {$k >= 2} {
			lassign $bin re im
			set p [expr {$re*$re + $im*$im}]
			if {$p > $best} {set best $p; set peak $k}
		}
		incr k
	}
	if {$peak == 0} {return ""}
	list [expr {2*$pi*$peak/$M}] [expr {0.6*2*$pi/$M}]
}

# The frequency (radians per sample) where the windowed fundamental is largest, within half (radians;
# default 0.3 bin) of w0 (golden section search: the window's main lobe is 4 bins wide either side,
# so there is one maximum within a bin of the peak)
proc dist::refineW {xw w0 {half ""}} {
	variable pi
	set N [llength $xw]
	set bin [expr {2*$pi/$N}]
	if {$half eq ""} {set half [expr {0.3*$bin}]}
	set a [expr {$w0-$half}]; set b [expr {$w0+$half}]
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
# or an error when the record has fewer than 4 periods or no harmonic below Nyquist.  With extras
# 0 only w, dc, c and a are computed (thdn and noise are "", fold and clipped empty): what the FFT
# panel and a reference channel need, in about half the time.
#
#Fewer than 4 periods: dc, the fundamental and its mirror at -w then lie within the window's main
#lobe (4 bins either side) and pull on each other; THD+N, noise and the harmonics come out wrong by
#up to 15 dB, depending on the start phase, and averaging doesn't remove it.
proc dist::analyse {x {w ""} {extras 1}} {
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
		set peak [peakW $xd]
		if {$peak eq ""} {error "no signal found"}
		lassign $peak w0 half
		if {($w0+$half)*$N/(2*$pi) < 4} {error "fewer than 4 periods in the record"}
		set w [refineW $xw $w0 $half]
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
	if {!$extras} {
		return [dict create w $w dc $dc c $c a $a thdn "" noise "" fold {} clipped 0 band ""]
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

# The mean square of the part of e (N = 2^k samples) from 0 to wb radians per sample, from its
# windowed spectrum (one-sided: bin 0 once, the others twice): for white noise sigma^2 wb/pi.
# e is the residual after the fitted dc, so bin 0 holds next to nothing; bins 1-3 (slow drift and
# hum below 4 periods) count as they do without a band.  (They were left out, so the band made
# THD+N lower than without one by whatever lay there, without saying so.)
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
	for {set k 0} {$k <= $kb} {incr k} {
		lassign [lindex $spec $k] re im
		set f [expr {($k == 0 || 2*$k == $N) ? 1 : 2}]
		set p [expr {$p + $f*($re*$re + $im*$im)}]
	}
	expr {$p/($N*$g2)}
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

#The accumulators are global arrays, by default dist::acc and dist::accPair (the Distortion
#Analyzer's); the FFT panel's high-resolution THD keeps its own (accVar), with the same rules.
proc dist::reset {{accVar ::dist::acc}} {
	upvar #0 $accVar acc
	array unset acc
	array set acc {n 0 clipped 0 sumW 0.0 sumW2 0.0 sumThdn 0.0 sumNoise 0.0 sumDc 0.0 K 0
		mode single fold {} foldCnt {}}
}

# Adds one analysed record (dist::analyse)
proc dist::add {m {accVar ::dist::acc}} {
	upvar #0 $accVar acc
	variable foldBins
	if {![info exists acc(n)]} {reset $accVar}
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
	#("" when analysed without extras)
	if {[dict get $m thdn] ne ""} {
		set acc(sumThdn) [expr {$acc(sumThdn) + [dict get $m thdn]}]
		set acc(sumNoise) [expr {$acc(sumNoise) + [dict get $m noise]}]
	}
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
	if {[llength [dict get $m fold]]} {
		lassign [dict get $m fold] fs fc
		set acc(fold) [lmap a $acc(fold) b $fs {expr {$a+$b}}]
		set acc(foldCnt) [lmap a $acc(foldCnt) b $fc {expr {$a+$b}}]
	}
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
proc dist::results {{accVar ::dist::acc}} {
	upvar #0 $accVar acc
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

# The most a harmonic that doesn't stand out of the noise of the average can be, in dB relative to
# the fundamental, from its noise (noiseDb, as dist::results gives it) after n captures: the level at
# which it would have counted (dist::margin).  The Distortion Analyzer and the FFT panel both show
# this for such a harmonic, and THD's upper limit is the sum of these.
proc dist::limitDb {noiseDb n} {
	if {$n < 2 || $noiseDb <= -999} {return -999.0}
	expr {$noiseDb + 10*log10([margin $n])}
}

# Rules the Distortion Analyzer and the FFT panel share for whether a capture is used:
# An error unless the fundamental of an analysed record (dist::analyse) is at least 4 A/D steps
# high (step in the record's units): smaller, the converter's own steps are a large part of it.
proc dist::checkSize {m step} {
	lassign [lindex [dict get $m a] 0] re im
	if {hypot($re,$im) < 4*$step} {
		error "the signal is less than 4 A/D steps high"
	}
}

# Whether a capture's A/D codes reach the converter's limits (mid: the mid-scale code, 1023 on the
# CGM-101): such a capture is left out
proc dist::clippedCodes {samples mid} {
	expr {[tcl::mathfunc::min {*}$samples] <= 1 || [tcl::mathfunc::max {*}$samples] >= 2*$mid}
}

# --- Two channels

# Measures A and B at A's frequency, both aligned to A's fundamental: {mA mB}.  A, the reference
# (the circuit's input), only needs its harmonics; extras as in dist::analyse, for B.
proc dist::analysePair {xA xB {extras 1}} {
	set mA [analyse $xA "" 0]
	set mB [analyse $xB [dict get $mA w] $extras]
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

proc dist::resetPair {{accVar ::dist::accPair}} {
	upvar #0 $accVar accPair
	array unset accPair
	set accPair(n) 0
}

# Adds a pair (dist::analysePair).  gains: how the circuit's gain at harmonic k, G_k, follows from
# its gain at the fundamental, G_1 = B_1/A_1:
#   "" or normal  a flat gain with a pure delay: G_k = |G_1| exp(i k arg G_1)
#   invert        the same for an inverting circuit: G_k = -|G_1| exp(i k arg(-G_1))
#   auto          both kept; dist::resultsPair chooses (the fundamental's phase, or near 90 degrees
#                 the even harmonics)
#   a list        of measured {re im} for k = 1..K (e.g. from the network analyser)
#The two flat models give the same G_k for odd k and opposite ones for even k: the fundamental
#alone can't tell an inverting circuit from one that shifts the phase by more than 90 degrees (a
#delay, a filter).  Taking more than 90 degrees as inverting (as before) left the input's even
#harmonics in the result, twice over, for such a circuit; near 90 degrees the even harmonics tell
#(see dist::resultsPair).
proc dist::addPair {pair {gains ""} {accVar ::dist::accPair}} {
	upvar #0 $accVar accPair
	if {![info exists accPair(n)]} {resetPair $accVar}
	lassign $pair mA mB
	set aA [dict get $mA a]; set aB [dict get $mB a]
	set K [expr {min([llength $aA], [llength $aB])}]
	lassign [lindex $aB 0] br bi
	lassign [lindex $aA 0] ar ai
	#G_1 = B_1/A_1
	set d [expr {$ar*$ar + $ai*$ai}]
	set gr [expr {($br*$ar + $bi*$ai)/$d}]; set gi [expr {($bi*$ar - $br*$ai)/$d}]
	set gmag [expr {hypot($gr,$gi)}]
	switch -- $gains {
		"" - normal {set mode normal; set signs {1}}
		invert {set mode invert; set signs {-1}}
		auto {set mode auto; set signs {1 -1}}
		default {set mode list; set signs {1}}
	}
	if {$accPair(n) == 0} {
		set accPair(K) $K
		set accPair(mode) $mode
		for {set k 1} {$k <= $K} {incr k} {
			foreach v {ar ai br bi} {set accPair($v,$k) 0.0}
			foreach s {1 -1} {foreach v {dr di d2} {set accPair($v,$k,$s) 0.0}}
			set accPair(dx,$k) 0.0
		}
		set accPair(gr) 0.0; set accPair(gi) 0.0
	}
	if {$K < $accPair(K)} {set accPair(K) $K}
	incr accPair(n)
	set accPair(gr) [expr {$accPair(gr) + $gr}]; set accPair(gi) [expr {$accPair(gi) + $gi}]
	for {set k 1} {$k <= $accPair(K)} {incr k} {
		lassign [lindex $aA [expr {$k-1}]] xr xi
		lassign [lindex $aB [expr {$k-1}]] yr yi
		foreach s $signs {
			if {$mode eq "list"} {
				lassign [lindex $gains [expr {$k-1}]] Gr Gi
			} else {
				set p [expr {$k*atan2($s*$gi, $s*$gr)}]
				set Gr [expr {$s*$gmag*cos($p)}]; set Gi [expr {$s*$gmag*sin($p)}]
			}
			#device's own: B_k - G_k A_k
			set dr [expr {$yr - ($Gr*$xr - $Gi*$xi)}]
			set di [expr {$yi - ($Gr*$xi + $Gi*$xr)}]
			set accPair(dr,$k,$s) [expr {$accPair(dr,$k,$s) + $dr}]
			set accPair(di,$k,$s) [expr {$accPair(di,$k,$s) + $di}]
			set accPair(d2,$k,$s) [expr {$accPair(d2,$k,$s) + $dr*$dr + $di*$di}]
			set dd($s) [list $dr $di]
		}
		#auto: Re(d(+1) conj d(-1)), for the noise of the models' difference (dist::resultsPair)
		if {$mode eq "auto"} {
			lassign $dd(1) pr pi; lassign $dd(-1) qr qi
			set accPair(dx,$k) [expr {$accPair(dx,$k) + $pr*$qr + $pi*$qi}]
		}
		foreach {v val} [list ar $xr ai $xi br $yr bi $yi] {set accPair($v,$k) [expr {$accPair($v,$k) + $val}]}
	}
}

# The device's own harmonics relative to B's fundamental: a dict with n, gain {re im} (B_1/A_1),
# h {k levelDb noiseDb found} for k = 2..K, thd, thdLimit and found as in dist::results, source:
# A's harmonics {k levelDb} relative to A's fundamental, and
#   inverting  1 when the inverting model is used
#   basis      how: set (a fixed model), phase (auto: the fundamental's phase, clearly near 0 or
#              180 degrees), even (auto: the phase is near 90 degrees, so the even harmonics decide),
#              conflict (auto: from the phase, but the even harmonics clearly fit the other model),
#              unclear (auto: phase near 90 degrees and the even harmonics too small to tell; their
#              leaning is used if they have one, else the phase's sign)
#   decided    1 for set, phase and even
#
#Auto.  The data can't tell the models apart in general: B_k = D_k + G_k A_k with the right model is
#the same as D'_k + (-G_k) A_k with D'_k = D_k + 2 G_k A_k.  So a circuit whose own even harmonic is
#about as large as the input's and opposite to it looks like the other polarity with little
#distortion.  Choosing by the even harmonics alone took such a non-inverting amplifier (0 degrees)
#as inverting and reported its H2 far too low (simulated, gain 2, circuit H2 -55 dBc: -72.8 dB;
#down to the noise when the circuit's H2 is twice the input's and opposite).  The phase of the
#fundamental is the better guide where it is clear: within 45 degrees of 0 (not inverting) or of
#180 (inverting).  Only in between, where a delay or a filter's lag can't be told from an inversion,
#the even harmonics decide, assuming the circuit's own even harmonics are smaller than the input's:
#then the input's cancel with the right model and double with the wrong one, so the right model
#leaves the smaller averaged residual, at least 2 times smaller in power.  Where the phase is clear
#but the even harmonics clearly fit the other model (a circuit lagging by more than 135 degrees, or
#the case above), it is flagged.  When the circuit's own even harmonics are more than about 17 dB
#above the input's, the models differ too little to tell (less than 2 times): the phase decides, or
#near 90 degrees it stays unclear.  Between about 3 and 17 dB above and near antiphase to the input's
#the data can't tell either, but the models do differ 2 times or more, so the wrong one can be taken
#(near 90 degrees as decided, past 135 degrees as by the phase).  Up to about 10 dB the wrong model
#even fits the assumption better, so no rule on these data can avoid it; set the polarity by hand.
proc dist::resultsPair {{accVar ::dist::accPair}} {
	upvar #0 $accVar accPair
	set n $accPair(n)
	if {$n == 0} {error "no captures"}
	set b1 [expr {hypot($accPair(br,1)/$n, $accPair(bi,1)/$n)}]
	set a1 [expr {hypot($accPair(ar,1)/$n, $accPair(ai,1)/$n)}]
	set s 1; set basis set
	switch -- $accPair(mode) {
		invert {set s -1}
		auto {
			#The even harmonics: dP = sum over even k of |mean d(+1)|^2 - |mean d(-1)|^2, the averaged
			#residuals the result shows (not the per-capture power, whose noise averaging doesn't
			#lower).  Written as Re(delta conj sigma) with delta = d(+1) - d(-1) = -2 G_k A_k (the
			#input's, through the circuit) and sigma = d(+1) + d(-1) = 2 B_k, whose noises are
			#independent; its variance from theirs.  Clear when dP stands out of its noise by the
			#same once-in-1000 test as the harmonics (z^2 = 2 margin), AND one model leaves at least
			#twice the (noise-corrected) power of the other.  Without the second condition a circuit
			#whose own even harmonics are well above the input's was flagged whenever the input's
			#could be resolved: dP = -4|GA|^2 - 4 Re(GA conj D) then takes its sign from the relative
			#phase of the two, not from the polarity, and the models differ by a dB or two.
			set dP 0.0; set varP 0.0; set rp(1) 0.0; set rp(-1) 0.0
			for {set k 2} {$k <= $accPair(K)} {incr k 2} {
				set ur [expr {$accPair(dr,$k,1)/$n}]; set ui [expr {$accPair(di,$k,1)/$n}]
				set wr [expr {$accPair(dr,$k,-1)/$n}]; set wi [expr {$accPair(di,$k,-1)/$n}]
				set dlr [expr {$ur - $wr}]; set dli [expr {$ui - $wi}]
				set sgr [expr {$ur + $wr}]; set sgi [expr {$ui + $wi}]
				set dl2 [expr {$dlr*$dlr + $dli*$dli}]; set sg2 [expr {$sgr*$sgr + $sgi*$sgi}]
				set dP [expr {$dP + $dlr*$sgr + $dli*$sgi}]
				if {$n > 2} {
					#variances of the means of delta and sigma (both components together)
					set p2 [expr {($accPair(d2,$k,1) + $accPair(d2,$k,-1))/$n}]
					set x2 [expr {2*$accPair(dx,$k)/$n}]
					set vd [expr {max(0.0, $p2 - $x2 - $dl2)/($n-1)}]
					set vs [expr {max(0.0, $p2 + $x2 - $sg2)/($n-1)}]
					set varP [expr {$varP + ($sg2*$vd + $dl2*$vs + $vd*$vs)/2}]
					#each model's averaged residual power less the noise of the average
					foreach t {1 -1} m2 [list [expr {$ur*$ur + $ui*$ui}] [expr {$wr*$wr + $wi*$wi}]] {
						set v [expr {max(0.0, $accPair(d2,$k,$t)/$n - $m2)/($n-1)}]
						set rp($t) [expr {$rp($t) + max(0.0, $m2 - $v)}]
					}
				}
			}
			set sEven [expr {$dP > 0 ? -1 : 1}]
			set lo [expr {min($rp(1), $rp(-1))}]; set hi [expr {max($rp(1), $rp(-1))}]
			set evenClear [expr {$n > 2 && $dP*$dP > 2*[margin $n]*$varP && $hi > 0 && $hi >= 2*$lo}]
			#A leaning, for the unclear case: the models at least 2 times apart (otherwise the sign of
			#dP comes from the relative phase of the circuit's and the input's harmonics, or from noise
			#when the input has none: then it picked the wrong sign about 1 run in 6) and dP at least
			#1 standard deviation.  Not 2: between 90 and 135 degrees the fallback, the phase's sign, is
			#always wrong, and a weak but right leaning is the better guess (2 standard deviations fell
			#back for most clean circuits with small input H2, leaving it doubled in the result)
			set evenLeans [expr {$n > 2 && $hi > 0 && $hi >= 2*$lo && $dP*$dP > $varP}]
			#cos of the fundamental's phase shift (mean gain B_1/A_1)
			set gr $accPair(gr); set gi $accPair(gi)
			set c [expr {hypot($gr,$gi) > 0 ? $gr/hypot($gr,$gi) : 1.0}]
			set sPhase [expr {$c < 0 ? -1 : 1}]
			if {abs($c) >= cos(acos(-1)/4)} {
				set s $sPhase
				set basis [expr {($evenClear && $sEven != $sPhase) ? "conflict" : "phase"}]
			} elseif {$evenClear} {
				set s $sEven
				set basis even
			} else {
				#Between 45 and 135 degrees: the phase's sign is right for a circuit lagging by less
				#than 90 degrees (inverting or not) and wrong for one lagging by 90 to 135.  A leaning
				#of the even harmonics is the better guess; without one the phase's sign is.
				set s [expr {$evenLeans ? $sEven : $sPhase}]
				set basis unclear
			}
		}
	}
	set decided [expr {$basis in {set phase even}}]
	set margin [margin $n]
	set h {}; set src {}; set sum2 0.0; set limit2 0.0; set found 0
	for {set k 2} {$k <= $accPair(K)} {incr k} {
		set mr [expr {$accPair(dr,$k,$s)/$n}]; set mi [expr {$accPair(di,$k,$s)/$n}]
		set mag2 [expr {$mr*$mr + $mi*$mi}]
		set pw [expr {$accPair(d2,$k,$s)/$n}]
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
		found $found source $src inverting [expr {$s < 0}] decided $decided basis $basis
}

dist::reset
dist::resetPair