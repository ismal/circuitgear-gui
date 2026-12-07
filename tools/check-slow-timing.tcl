#File: tools/check-slow-timing.tcl
#
#Regression test for the slow-rate capture timing of a CGM-101 (the "slip" fixed in
#Device1-boffin5.hex: one sample missing where the first 512 samples were complete, so the record
#jumped by one sample period shortly before the trigger point).
#
#  wish tools/check-slow-timing.tcl          (generator output connected to channel A)
#
#It starts the GUI, sets the generator to a sine of about 870-900 Hz (built-in table, word 4096) and
#takes 6 captures at 1 ms/div and at 2 ms/div (52 and 26 kS/s, the TCD0 sampling interrupt).  For
#each capture it fits one frequency and phase to samples 0-383 and 640-1023 together (by the phase
#difference between the two halves), then measures the phase in 16-sample windows from 352 to 671,
#around the trigger point, in sample periods.  A record without gaps stays within a small fraction
#of a sample everywhere; the old firmware showed a step of 0.85-0.9 samples.  PASS when every window
#of every capture is within 0.35 samples (the device gives 0.15-0.17; a missing sample 0.5-1).
#
#Only scope and generator commands are sent (no 'E', '*' or 'WX'); the generator is left at the
#built-in sine with amplitude 0.  The result is shown in a message box and on stdout.

set appDir [file dirname [file dirname [file normalize [info script]]]]
set argv {}
cd $appDir
source [file join $appDir stub.tcl]

namespace eval ::slowCheck {}
rename sendCommand ::slowCheck::_send
proc sendCommand {cmd} {
	if {[string match "E *" $cmd] || [string match "\\**" $cmd] || $cmd eq "WX"} return
	::slowCheck::_send $cmd
}

namespace eval ::slowCheck {
	variable pi [expr {acos(-1)}]
	variable limit 0.35
	variable report {}
}

proc ::slowCheck::pause {ms} {set ::slowCheck::_p 0; after $ms {set ::slowCheck::_p 1}; vwait ::slowCheck::_p}
proc ::slowCheck::capture {} {
	set c0 $scope::lastCapture
	set w 0
	while {$scope::lastCapture == $c0 && [incr w] < 300} {pause 10}
	return [expr {$scope::lastCapture != $c0}]
}
proc ::slowCheck::setTimebase {tb} {
	foreach dir {out in} {
		for {set k 0} {$k < 30} {incr k} {
			if {abs($timebase::timebaseSetting-$tb) < 1e-12 && $timebase::timebaseMode eq "normal"} {return 1}
			timebase::adjustTimebase $dir; update; pause 50
		}
	}
	return 0
}
#Least squares a sin(w n) + b cos(w n) + c over the samples x, n counted from n0: {a b c}
proc ::slowCheck::fitAB {x n0 w} {
	foreach k {ss sc s cc c ys yc y n} {set $k 0.0}
	set i $n0
	foreach v $x {
		set si [expr {sin($w*$i)}]; set co [expr {cos($w*$i)}]
		set ss [expr {$ss+$si*$si}]; set sc [expr {$sc+$si*$co}]; set s [expr {$s+$si}]
		set cc [expr {$cc+$co*$co}]; set c [expr {$c+$co}]; set n [expr {$n+1}]
		set ys [expr {$ys+$v*$si}]; set yc [expr {$yc+$v*$co}]; set y [expr {$y+$v}]
		incr i
	}
	set M [list [list $ss $sc $s $ys] [list $sc $cc $c $yc] [list $s $c $n $y]]
	for {set i 0} {$i < 3} {incr i} {
		for {set j [expr {$i+1}]} {$j < 3} {incr j} {
			set q [expr {[lindex $M $j $i]/[lindex $M $i $i]}]
			for {set k $i} {$k < 4} {incr k} {lset M $j $k [expr {[lindex $M $j $k]-$q*[lindex $M $i $k]}]}
		}
	}
	set r3 {0 0 0}
	for {set i 2} {$i >= 0} {incr i -1} {
		set r [lindex $M $i 3]
		for {set k [expr {$i+1}]} {$k < 3} {incr k} {set r [expr {$r-[lindex $M $i $k]*[lindex $r3 $k]}]}
		lset r3 $i [expr {$r/[lindex $M $i $i]}]
	}
	return $r3
}
proc ::slowCheck::wrap {a} {variable pi; expr {atan2(sin($a), cos($a))}}
#The frequency (Hz) from the first and last rising crossings of the mean, interpolated: within about
#0.1%.  The generator runs on its own clock (3.8% above the nominal step on the tested unit), so the
#frequency is measured, not assumed.
proc ::slowCheck::crossings {x fs} {
	set m [expr {[tcl::mathop::+ {*}$x]/double([llength $x])}]
	set first ""; set last ""; set n 0
	for {set i 1} {$i < [llength $x]} {incr i} {
		set a [expr {[lindex $x [expr {$i-1}]]-$m}]; set b [expr {[lindex $x $i]-$m}]
		if {$a < 0 && $b >= 0} {
			set t [expr {$i-1+$a/($a-$b)}]
			if {$first eq ""} {set first $t} else {set last $t; incr n}
		}
	}
	if {$n < 2} {return 0}
	expr {$n*$fs/($last-$first)}
}
#The largest phase offset (sample periods) of the 16-sample windows 352..671 from the fit to the
#outer samples, for one capture x at fs; f0 is used only when the crossings give no frequency
proc ::slowCheck::worst {x fs f0} {
	variable pi
	set fc [crossings $x $fs]
	if {$fc > 0} {set f0 $fc}
	#Frequency: the one where the phases of samples 0-383 and 640-1023 agree best (0.005% steps,
	#within 1% of the crossings' estimate)
	set best 1e99; set bw 0
	for {set i -200} {$i <= 200} {incr i} {
		set w [expr {2*$pi*$f0*(1+$i*0.00005)/$fs}]
		lassign [fitAB [lrange $x 0 383] 0 $w] a1 b1
		lassign [fitAB [lrange $x 640 1023] 640 $w] a2 b2
		set d [expr {abs([wrap [expr {atan2($b2,$a2)-atan2($b1,$a1)}]])}]
		if {$d < $best} {set best $d; set bw $w}
	}
	lassign [fitAB [lrange $x 0 383] 0 $bw] a0 b0
	set ph0 [expr {atan2($b0,$a0)}]
	set worst 0.0
	for {set s 352} {$s < 672} {incr s 16} {
		lassign [fitAB [lrange $x $s [expr {$s+15}]] $s $bw] a b
		set d [expr {abs([wrap [expr {atan2($b,$a)-$ph0}]])/$bw}]
		if {$d > $worst} {set worst $d}
	}
	list $worst [expr {$bw*$fs/(2*$pi)}]
}

proc ::slowCheck::run {} {
	variable limit
	variable report
	if {($::deviceType ne "mini") || ($usbSerial::serialStatus ne "Connected")} {
		tk_messageBox -icon error -title "Slow-rate timing" -message "No CGM-101 connected."
		exit 2
	}
	set w [wave::getWavePath]
	$w.wave.sine invoke; update
	sendCommand "WF0 16 0"
	sendCommand "WA3000"
	set trigger::triggerSource A; set trigger::triggerSlope rising
	set trigger::triggerMode Auto; trigger::selectTriggerMode
	set vertical::verticalIndexA 3; vertical::adjustVertical .scope.verticalA A same
	set pass 1
	lappend report "Firmware: [expr {$usbSerial::firmwarePatch eq "" ? "original (no 'g')" : $usbSerial::firmwarePatch}]"
	foreach tb {1E-3 2E-3} {
		if {![setTimebase $tb]} {lappend report "could not set $tb s/div"; set pass 0; continue}
		pause 500; capture; capture
		set fs [timebase::getSamplingRate]
		set worstAll 0.0; set n 0; set fit 0
		for {set c 0} {$c < 6} {incr c} {
			if {![capture]} continue
			set x [lindex $scope::scopeData 0]
			if {[llength $x] != 1024} continue
			lassign [worst $x $fs 870.5] wc fit
			set worstAll [expr {max($worstAll, $wc)}]
			incr n
		}
		set ok [expr {$n >= 4 && $worstAll <= $limit}]
		if {!$ok} {set pass 0}
		lappend report [format "%s s/div, %.0f S/s, %d captures, sine %.1f Hz: largest offset %.2f samples -> %s" \
			$tb $fs $n $fit $worstAll [expr {$ok ? "ok" : "FAIL"}]]
	}
	$w.wave.sine invoke; update
	sendCommand "WA0"
	wave::sendFrequency $wave::waveFrequency
	lappend report [expr {$pass ? "PASS: no time slip at the slow rates" : "FAIL: the record has a time step (limit $limit samples)"}]
	puts [join $report \n]
	tk_messageBox -icon [expr {$pass ? "info" : "warning"}] -title "Slow-rate timing" -message [join $report \n]
	exit [expr {$pass ? 0 : 1}]
}

after 3000 ::slowCheck::run
