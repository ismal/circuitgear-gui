#File: distortionGui.tcl
#
#Distortion Analyzer window (Tools > Distortion Analyzer): harmonic distortion averaged over many
#captures with the engine in distortion.tcl (DiAna's synchronous averaging, see there).
#
#Each capture the scope delivers (scope::processData calls distgui::capture) is converted to input
#voltages with the vertical settings it was taken with and analysed after the next capture has
#been requested, so the scope keeps running; a capture that arrives while one is still waiting
#replaces it.  The analysis takes 50-80 ms per capture (twice that with a reference), and the next
#one starts at least half that time later, so the rest of the GUI gets its turn: about 8 captures
#per second are used, and the scope itself runs at about half its usual rate meanwhile.  Any change
#of channel, settings, timebase or vertical range starts the average again.
#
#With "Subtract the other channel" the other channel is taken as the circuit's input: the window
#shows what the circuit itself adds (its output's harmonics minus what its gain makes of the input's
#harmonics), assuming a flat gain with a delay up to the highest harmonic.

#The engine gets input voltages, not A/D codes: clipping is checked on the codes here instead
set dist::clipLow -1e300
set dist::clipHigh 1e300

.menubar.tools.toolsMenu add command	\
	-label "Distortion Analyzer"	\
	-command distgui::openWindow
.menubar.tools.toolsMenu add separator

#A button in the Hardware Mode panel next to the oscilloscope and network analyser.  Its icon is
#drawn here on the network analyser's empty grid (25x25): a fundamental and falling harmonics in
#the icons' red, appearing one by one when the mouse enters, like the other mode icons.
namespace eval distgui {
	variable iconFrames 6
	variable iconIndex 0
}
for {set i 0} {$i < $distgui::iconFrames} {incr i} {
	set distIcon($i) [image create photo -width 25 -height 25]
	$distIcon($i) copy $netIcon(0)
	set bar 0
	foreach {x h} {4 17 8 6 12 11 16 4 20 8} {
		if {$bar >= $i} break
		$distIcon($i) put #e03030 -to $x [expr {22-$h}] [expr {$x+2}] 22
		incr bar
	}
}
button .modes.dist	\
	-image $distIcon([expr {$distgui::iconFrames-1}])	\
	-command distgui::fromModeButton
bind .modes.dist <Enter> distgui::animateIcon
grid .modes.dist -row 0 -column 3 -padx 10 -pady 5

proc distgui::animateIcon {} {
	showModeTooltip .modes.dist "Distortion Analyzer\nTHD, harmonics"
	bind .modes.dist <Any-Leave>    [list after 1 [list destroy .modes.dist.tooltip]]
	bind .modes.dist <Any-KeyPress> [list after 1 [list destroy .modes.dist.tooltip]]
	bind .modes.dist <Any-Button>   [list after 1 [list destroy .modes.dist.tooltip]]
	set distgui::iconIndex 0
	distgui::animateIconService
}

proc distgui::animateIconService {} {
	if {$distgui::iconIndex < $distgui::iconFrames} {
		.modes.dist configure -image $::distIcon($distgui::iconIndex)
		incr distgui::iconIndex
		after 80 distgui::animateIconService
	}
}

# The mode button: the analyser works on the oscilloscope's captures, so it goes back to the
# oscilloscope first (from the network analyser), then opens the window
proc distgui::fromModeButton {} {
	if {$::opMode ne "CircuitGear"} {
		set ::opMode "CircuitGear"
		net::toggleOpMode
	}
	distgui::openWindow
}

namespace eval distgui {
	#Settings
	variable channel A
	variable reference 0
	#auto (from the fundamentals' phases), normal or inverting
	variable polarity auto
	variable harmonics 10
	#captures to average, 0 = until Stop
	variable count 64
	#THD+N bandwidth in Hz, empty = up to half the sample rate
	variable band 20000
	#State
	variable running 0
	variable pending ""
	variable afterId ""
	#When the last analysis ended and how long it took (ms)
	variable lastEnd 0
	variable lastMs 0
	variable key ""
	variable skipped 0
	variable clipped 0
	variable lastError ""
	variable inverting 0
	variable done 0
	variable lastPeriods 0
	variable lastKmax 0
	variable lastFs 0
	variable lastCode ""
	#Readouts
	variable status "Stopped.  Start averages the next captures."
	variable freqText "-"
	variable fundText "-"
	variable thdText "-"
	variable thdnText "-"
	variable noiseText "-"
	variable gainText ""
	variable deviceText ""
	variable adviceText ""
	#Plot geometry
	variable barW 620
	variable barH 180
	variable resW 620
	variable resH 120
}

proc distgui::openWindow {} {
	if {[winfo exists .dist]} {
		wm deiconify .dist
		raise .dist
		return
	}
	set w .dist
	toplevel $w
	wm title $w "Distortion Analyzer"
	wm resizable $w 0 0

	label $w.title -text "Distortion Analyzer" -font {-weight bold -size 14}
	message $w.intro -aspect 900 -text "Harmonics measured at exact multiples of the\
		fundamental and averaged over many captures in step with it: noise falls with the number\
		of captures, distortion stays.  Choose a timebase with at least 10 periods on the screen\
		and the harmonics below half the sample rate."

	#--- Settings
	set s $w.settings
	labelframe $s -text "Settings"
	label $s.chLabel -text "Channel:"
	frame $s.ch
	foreach c {A B} {
		set b $s.ch.[string tolower $c]
		radiobutton $b -text $c -value $c -variable distgui::channel -command distgui::settingsChanged
		pack $b -side left
	}
	checkbutton $s.ref -text "Subtract the other channel (the circuit's input)"	\
		-variable distgui::reference -command distgui::settingsChanged
	label $s.polLabel -text "Circuit:"
	frame $s.pol
	foreach {value text} {auto "Auto" normal "Not inverting" inverting "Inverting"} {
		radiobutton $s.pol.$value -text $text -value $value -variable distgui::polarity	\
			-command distgui::settingsChanged
		pack $s.pol.$value -side left
	}
	label $s.harmLabel -text "Harmonics up to:"
	spinbox $s.harm -from 2 -to 50 -width 4 -state readonly -textvariable distgui::harmonics	\
		-command distgui::settingsChanged
	label $s.countLabel -text "Captures:"
	frame $s.count
	foreach {value text} {16 16 64 64 256 256 1000 1000 0 "Until Stop"} {
		radiobutton $s.count.c$value -text $text -value $value -variable distgui::count	\
			-command distgui::settingsChanged
		pack $s.count.c$value -side left
	}
	label $s.bandLabel -text "THD+N band (Hz):"
	frame $s.band
	entry $s.band.value -textvariable distgui::band -width 8 -justify right
	label $s.band.hint -text "empty: up to half the sample rate"
	pack $s.band.value $s.band.hint -side left
	bind $s.band.value <KeyRelease> distgui::settingsChanged
	message $s.note -aspect 1100 -text "The generator's 8-bit steps put images near 256 times its\
		frequency, which alias into the band at the slower timebases: for the THD+N of a circuit,\
		low-pass filter the generator output (30-50 kHz).  THD and the harmonics are not affected."

	grid $s.chLabel -row 0 -column 0 -sticky w -padx 4
	grid $s.ch -row 0 -column 1 -sticky w
	grid $s.ref -row 1 -column 0 -columnspan 2 -sticky w -padx 4
	grid $s.polLabel -row 2 -column 0 -sticky w -padx {24 4}
	grid $s.pol -row 2 -column 1 -sticky w
	grid $s.harmLabel -row 3 -column 0 -sticky w -padx 4
	grid $s.harm -row 3 -column 1 -sticky w
	grid $s.countLabel -row 4 -column 0 -sticky w -padx 4
	grid $s.count -row 4 -column 1 -sticky w
	grid $s.bandLabel -row 5 -column 0 -sticky w -padx 4
	grid $s.band -row 5 -column 1 -sticky w
	grid $s.note -row 6 -column 0 -columnspan 2 -sticky w -padx 4 -pady {2 4}

	#--- Buttons
	frame $w.buttons
	button $w.buttons.start -text "Start" -width 9 -command distgui::start
	button $w.buttons.stop -text "Stop" -width 9 -command distgui::stop
	button $w.buttons.export -text "Export..." -width 9 -command distgui::export
	button $w.buttons.close -text "Close" -width 9 -command {destroy .dist}
	pack $w.buttons.start $w.buttons.stop $w.buttons.export $w.buttons.close -side left -padx 4

	#--- Results
	set r $w.results
	labelframe $r -text "Results"
	set row 0
	foreach {name var} {"Frequency:" freqText "Fundamental:" fundText "THD:" thdText
			"THD+N:" thdnText "Noise:" noiseText} {
		label $r.l$row -text $name
		label $r.v$row -textvariable distgui::$var -font TkFixedFont -anchor w
		grid $r.l$row -row $row -column 0 -sticky w -padx 4
		grid $r.v$row -row $row -column 1 -sticky w
		incr row
	}
	label $r.gain -textvariable distgui::gainText -font TkFixedFont -anchor w -justify left
	label $r.device -textvariable distgui::deviceText -font TkFixedFont -anchor w -justify left
	label $r.status -textvariable distgui::status -anchor w -justify left -wraplength 330
	label $r.advice -textvariable distgui::adviceText -anchor w -justify left -wraplength 330	\
		-foreground #a04000
	grid $r.gain -row $row -column 0 -columnspan 2 -sticky w -padx 4; incr row
	grid $r.device -row $row -column 0 -columnspan 2 -sticky w -padx 4; incr row
	grid $r.status -row $row -column 0 -columnspan 2 -sticky w -padx 4 -pady {4 0}; incr row
	grid $r.advice -row $row -column 0 -columnspan 2 -sticky w -padx 4 -pady {2 4}

	#--- Harmonics: bar chart and table
	set h $w.harm
	labelframe $h -text "Harmonics (dB relative to the fundamental)"
	canvas $h.bars -width $distgui::barW -height $distgui::barH -background white -highlightthickness 0
	text $h.table -width 46 -height 10 -font TkFixedFont -wrap none -yscrollcommand [list $h.scroll set]
	scrollbar $h.scroll -command [list $h.table yview]
	grid $h.bars -row 0 -column 0 -padx 4 -pady 4
	grid $h.table -row 0 -column 1 -sticky ns -pady 4
	grid $h.scroll -row 0 -column 2 -sticky ns -pady 4

	#--- Residual
	set res $w.res
	labelframe $res -text "Residual: the signal minus its fundamental over one period, averaged"
	canvas $res.plot -width $distgui::resW -height $distgui::resH -background white -highlightthickness 0
	grid $res.plot -row 0 -column 0 -padx 4 -pady 4

	grid $w.title -row 0 -column 0 -columnspan 2 -sticky w -padx 6
	grid $w.intro -row 1 -column 0 -columnspan 2 -sticky w -padx 6
	grid $w.settings -row 2 -column 0 -sticky nsew -padx 6 -pady 4
	grid $w.results -row 2 -column 1 -sticky nsew -padx 6 -pady 4
	grid $w.buttons -row 3 -column 0 -columnspan 2 -pady 2
	grid $w.harm -row 4 -column 0 -columnspan 2 -padx 6 -pady 4 -sticky w
	grid $w.res -row 5 -column 0 -columnspan 2 -padx 6 -pady {0 6} -sticky w

	bind $w <Destroy> {if {"%W" eq ".dist"} distgui::closed}
	distgui::drawBars {}
	distgui::drawResidual {} 0
	distgui::buttons
}

proc distgui::closed {} {
	variable running 0
	variable afterId
	variable pending ""
	after cancel $afterId
	set afterId ""
}

proc distgui::buttons {} {
	if {![winfo exists .dist]} return
	.dist.buttons.start configure -text [expr {$distgui::running ? "Restart" : "Start"}]
	.dist.buttons.stop configure -state [expr {$distgui::running ? "normal" : "disabled"}]
}

proc distgui::start {} {
	variable running
	if {$usbSerial::serialStatus ne "Connected"} {
		tk_messageBox -parent .dist -icon warning -title "Distortion Analyzer" -type ok	\
			-message "No device is connected."
		return
	}
	set running 1
	distgui::clear
	set distgui::status "Waiting for captures (the scope must be running, not stopped in Single-Shot)."
	distgui::buttons
}

proc distgui::stop {} {
	variable running 0
	variable pending ""
	if {$distgui::done} {return}
	set distgui::status "Stopped after [distgui::countText]."
	distgui::buttons
}

proc distgui::clear {} {
	variable key ""
	variable skipped 0
	variable clipped 0
	variable lastError ""
	variable done 0
	dist::reset
	dist::resetPair
}

# A setting in the window changed: the average so far no longer applies
proc distgui::settingsChanged {} {
	if {$distgui::running} {
		distgui::clear
		set distgui::status "Settings changed: averaging again."
	}
}

# The bandwidth entry: a positive number of Hz, or "" for none
proc distgui::bandHz {} {
	set b [string trim $distgui::band]
	if {[string is double -strict $b] && $b > 0 && $b < 1e7} {return $b}
	return ""
}

# Called for every capture shown in oscilloscope mode (scope::processData)
proc distgui::capture {} {
	variable running
	variable pending
	variable afterId
	if {!$running || ![winfo exists .dist]} return
	set pending [dict create data $scope::scopeData fs [timebase::getSamplingRate]	\
		snapA [vertical::conversionSnapshot A] snapB [vertical::conversionSnapshot B]	\
		code [timebase::getPrescaler]]
	if {$afterId eq ""} {
		#After the next capture request (scheduled with after 0), so the scope keeps going, and at
		#least half the last analysis' time after it ended: back to back, a capture would always be
		#waiting when an analysis ends, and code that calls "update" (which returns only once no
		#events are left) would not get control back while the analyser runs
		set afterId [after [expr {max(1, $distgui::lastEnd + $distgui::lastMs/2 - [clock milliseconds])}] distgui::process]
	}
}

# A capture's samples as input voltages, with the snapshot of its vertical settings
proc distgui::volts {samples snap} {
	lassign $snap mid step gnd invert
	set sign [expr {$invert ? -1 : 1}]
	lmap s $samples {expr {$sign*(($mid-$s)*$step - $gnd)}}
}

proc distgui::isClipped {samples snap} {
	set mid [lindex $snap 0]
	expr {[tcl::mathfunc::min {*}$samples] <= 1 || [tcl::mathfunc::max {*}$samples] >= 2*$mid}
}

proc distgui::countText {} {
	set n [expr {[info exists dist::acc(n)] ? $dist::acc(n) : 0}]
	set t [expr {$distgui::count > 0 ? "$n of $distgui::count captures" : "$n captures"}]
	if {$distgui::skipped} {append t ", $distgui::skipped not usable"}
	if {$distgui::clipped} {append t ", $distgui::clipped clipped"}
	return $t
}

proc distgui::process {} {
	variable lastMs
	variable lastEnd
	set t0 [clock milliseconds]
	distgui::analyseOne
	set lastEnd [clock milliseconds]
	set lastMs [expr {$lastEnd - $t0}]
}

proc distgui::analyseOne {} {
	variable afterId ""
	variable pending
	variable running
	variable key
	if {!$running || $pending eq "" || ![winfo exists .dist]} return
	set p $pending
	set pending ""
	if {$distgui::done} return

	set fs [dict get $p fs]
	set ch $distgui::channel
	set other [expr {$ch eq "A" ? "B" : "A"}]
	set snapM [dict get $p snap$ch]
	set snapR [dict get $p snap$other]
	set bandHz [distgui::bandHz]
	#Everything the average depends on (the ground marker position doesn't matter)
	set newKey [list $ch $distgui::reference $distgui::polarity $distgui::harmonics $bandHz $fs	\
		[lindex $snapM 1] [lindex $snapM 3] [expr {$distgui::reference ? [lrange $snapR 1 1] : ""}]]
	if {$newKey ne $key} {
		if {$key ne ""} {set distgui::status "Timebase or range changed: averaging again."}
		distgui::clear
		set key $newKey
	}
	set distgui::lastFs $fs
	set distgui::lastCode [dict get $p code]

	set data [dict get $p data]
	set rawM [lindex $data [expr {$ch eq "A" ? 0 : 1}]]
	set rawR [lindex $data [expr {$other eq "A" ? 0 : 1}]]
	if {[distgui::isClipped $rawM $snapM] || ($distgui::reference && [distgui::isClipped $rawR $snapR])} {
		incr distgui::clipped
		set distgui::status "Clipped capture left out ([distgui::countText]): lower the amplitude or\
			choose a larger V/div."
		return
	}
	set vM [distgui::volts $rawM $snapM]
	set dist::K $distgui::harmonics
	set dist::band [expr {($bandHz ne "" && $bandHz < $fs/2) ? 2*acos(-1)*$bandHz/$fs : ""}]
	set err [catch {
		if {$distgui::reference} {
			set pair [dist::analysePair [distgui::volts $rawR $snapR] $vM]
			lassign $pair mR mM
			if {$dist::accPair(n) == 0} {
				#Inverting or not: fixed for the whole average.  Auto: the output's fundamental more
				#than 90 degrees from the input's (B's fundamental phase relative to A's)
				switch $distgui::polarity {
					inverting {set distgui::inverting 1}
					normal {set distgui::inverting 0}
					default {set distgui::inverting [expr {[lindex [dict get $mM a] 0 0] < 0}]}
				}
			}
			dist::addPair $pair [expr {$distgui::inverting ? "invert" : ""}]
			dist::add $mM
			set wNow [dict get $mR w]
		} else {
			set m [dist::analyse $vM]
			dist::add $m
			set wNow [dict get $m w]
		}
	} msg]
	if {$err} {
		incr distgui::skipped
		set distgui::lastError $msg
		set distgui::status "Capture not usable: $msg ([distgui::countText])."
		distgui::advice "" $fs
		return
	}
	set distgui::lastPeriods [expr {$wNow*[llength $vM]/(2*acos(-1))}]
	set distgui::lastKmax [expr {int(acos(-1)/$wNow)}]
	distgui::show
	if {$distgui::count > 0 && $dist::acc(n) >= $distgui::count} {
		set distgui::done 1
		set running 0
		set distgui::status "Done: [distgui::countText].  Restart averages again."
		distgui::buttons
	} else {
		set distgui::status "Averaging: [distgui::countText]."
	}
	distgui::advice $wNow $fs
}

# Hints about the timebase and the firmware
proc distgui::advice {w fs} {
	set t {}
	if {$w ne ""} {
		if {$distgui::lastPeriods < 10} {
			lappend t [format "Only %.1f periods per capture: a slower timebase resolves the\
				frequency better." $distgui::lastPeriods]
		}
		if {$distgui::lastKmax < $distgui::harmonics} {
			lappend t [format "Harmonics above H%d are beyond half the sample rate (%.0f Hz): a\
				faster timebase measures more of them." $distgui::lastKmax [expr {$fs/2}]]
		}
	}
	set code $distgui::lastCode
	if {$::deviceType eq "mini" && $code ne "" && !([string is integer $code] && $code <= 5)
			&& ![usbSerial::firmwareHas slipfix]} {
		lappend t "This firmware drops a sample at 1 ms/div and slower, which spreads the\
			spectrum: use 0.5 ms/div or faster, or Device1-boffin5.hex or later."
	}
	set distgui::adviceText [join $t "\n"]
}

proc distgui::db {ratio} {
	if {$ratio <= 0} {return "-inf"}
	format %.1f [expr {20*log10($ratio)}]
}
proc distgui::pct {ratio} {
	if {$ratio >= 0.01} {return [format %.3f [expr {100*$ratio}]]}
	format %.5f [expr {100*$ratio}]
}

# The readouts, table and plots from the averages so far
proc distgui::show {} {
	if {![winfo exists .dist]} return
	set r [dist::results]
	set fs $distgui::lastFs
	set pi [expr {acos(-1)}]
	set f [expr {[dict get $r w]*$fs/(2*$pi)}]
	set fsd [expr {[dict get $r wSd]*$fs/(2*$pi)}]
	set distgui::freqText [format "%.3f Hz (sd %.3f)" $f $fsd]
	set vrms [expr {abs([dict get $r amp1])/sqrt(2)}]
	set distgui::fundText [format "%.4f V rms (%.1f dBV)" $vrms [expr {$vrms > 0 ? 20*log10($vrms) : -999}]]
	set thd [dict get $r thd]
	set distgui::thdText "[distgui::pct $thd] % ([distgui::db $thd] dB), H2-H[expr {[llength [dict get $r h]]+1}]"
	set thdn [dict get $r thdn]
	set bandHz [distgui::bandHz]
	set bandText [expr {($bandHz ne "" && $bandHz < $fs/2) ? "to [format %g $bandHz] Hz" : "to [format %.0f [expr {$fs/2}]] Hz"}]
	set distgui::thdnText "[distgui::pct $thdn] % ([distgui::db $thdn] dB) $bandText"
	set distgui::noiseText "[distgui::db [dict get $r noise]] dB without the harmonics"
	set rows {}
	if {$distgui::reference} {
		set rp [dist::resultsPair]
		lassign [dict get $rp gain] gr gi
		set g [expr {hypot($gr,$gi)}]
		set distgui::gainText [format "Circuit gain: %.4f (%.2f dB), phase %.1f deg, %s" $g	\
			[expr {$g > 0 ? 20*log10($g) : -999}] [expr {atan2($gi,$gr)*180/$pi}]	\
			[expr {$distgui::inverting ? "inverting" : "not inverting"}]]
		set distgui::deviceText "Circuit's own THD: [distgui::pct [dict get $rp thd]] % ([distgui::db [dict get $rp thd]] dB)"
		set rows [lmap out [dict get $r h] dev [dict get $rp h] src [dict get $rp source] {
			if {$out eq "" || $dev eq ""} continue
			list [lindex $dev 0] [lindex $dev 1] [lindex $dev 2] [lindex $out 1] [lindex $src 1]
		}]
		distgui::table $rows 1
	} else {
		set distgui::gainText ""
		set distgui::deviceText ""
		set rows [lmap h [dict get $r h] {list [lindex $h 0] [lindex $h 1] [lindex $h 2] [lindex $h 3]}]
		distgui::table $rows 0
	}
	distgui::drawBars $rows
	distgui::drawResidual [dict get $r residual] [dict get $r amp1]
}

# Is a level resolved: 6 dB above the noise of the average (and at least 2 captures)
proc distgui::resolved {level noise} {
	expr {$dist::acc(n) >= 2 && $level > $noise + 6}
}

proc distgui::table {rows pair} {
	set t .dist.harm.table
	$t configure -state normal
	$t delete 1.0 end
	if {$pair} {
		$t insert end "     Circuit   noise   Output   Input\n"
		foreach row $rows {
			lassign $row k lev noise out src
			set mark [expr {[distgui::resolved $lev $noise] ? " " : "<"}]
			$t insert end [format "H%-2d %s%6.1f  %6.1f   %6.1f  %6.1f\n" $k $mark $lev $noise $out $src]
		}
	} else {
		$t insert end "     Level    noise  power avg\n"
		foreach row $rows {
			lassign $row k lev noise pw
			set mark [expr {[distgui::resolved $lev $noise] ? " " : "<"}]
			$t insert end [format "H%-2d %s%6.1f   %6.1f   %6.1f\n" $k $mark $lev $noise $pw]
		}
	}
	$t insert end "\n< : not above the noise of the average"
	$t configure -state disabled
}

# Bar chart of the harmonics (rows: {k level noise ...}); with a reference the circuit's own level
proc distgui::drawBars {rows} {
	set c .dist.harm.bars
	if {![winfo exists $c]} return
	$c delete all
	set W $distgui::barW; set H $distgui::barH
	set x0 46; set x1 [expr {$W-8}]; set y0 10; set y1 [expr {$H-24}]
	set top -20.0
	foreach row $rows {
		set lev [lindex $row 1]
		if {$lev > $top} {set top [expr {min(0.0, 20*ceil($lev/20.0))}]}
	}
	#The 11-bit A/D gets the noise of the average to about -96 dB after 64 captures and -108 dB
	#after 1000, so -120 dB is the floor; go lower only when a noise line would fall below it
	set bottom -120.0
	foreach row $rows {
		while {[lindex $row 2] < $bottom} {set bottom [expr {$bottom-20}]}
	}
	set ypos [list apply {{v top bottom y0 y1} {
		set v [expr {max($bottom, min($top, $v))}]
		expr {$y0 + ($top-$v)/($top-$bottom)*($y1-$y0)}
	}}]
	for {set d $top} {$d >= $bottom} {set d [expr {$d-20}]} {
		set y [{*}$ypos $d $top $bottom $y0 $y1]
		$c create line $x0 $y $x1 $y -fill #d8d8d8
		$c create text [expr {$x0-4}] $y -text [format %.0f $d] -anchor e -font TkSmallCaptionFont
	}
	$c create rectangle $x0 $y0 $x1 $y1 -outline #808080
	if {![llength $rows]} {
		$c create text [expr {($x0+$x1)/2}] [expr {($y0+$y1)/2}] -text "No results yet" -fill #808080
		return
	}
	set n [llength $rows]
	set slot [expr {double($x1-$x0)/$n}]
	set bw [expr {max(2.0, $slot*0.6)}]
	set i 0
	foreach row $rows {
		lassign $row k lev noise out
		set xc [expr {$x0 + ($i+0.5)*$slot}]
		set yl [{*}$ypos $lev $top $bottom $y0 $y1]
		set yn [{*}$ypos $noise $top $bottom $y0 $y1]
		if {$distgui::reference && $out ne ""} {
			#the output's own level (input harmonics included), as an outline behind
			set yo [{*}$ypos $out $top $bottom $y0 $y1]
			$c create rectangle [expr {$xc-$bw/2-2}] $yo [expr {$xc+$bw/2+2}] $y1 -outline #909090
		}
		if {[distgui::resolved $lev $noise]} {
			$c create rectangle [expr {$xc-$bw/2}] $yl [expr {$xc+$bw/2}] $y1 -fill #2f6fb0 -outline #2f6fb0
		} else {
			#not 6 dB above the noise of the average: pale, the level is an upper bound
			$c create rectangle [expr {$xc-$bw/2}] $yl [expr {$xc+$bw/2}] $y1 -fill #cfdff0 -outline #9ab8d8
		}
		#noise of the average
		$c create line [expr {$xc-$slot/2+1}] $yn [expr {$xc+$slot/2-1}] $yn -fill #d04040
		if {$slot >= 16 || $i % 2 == 0} {
			$c create text $xc [expr {$y1+10}] -text $k -font TkSmallCaptionFont
		}
		incr i
	}
	set legend [list "blue: measured" #2f6fb0 "pale: within noise" #7fa3c8 "red: noise of the average" #d04040]
	if {$distgui::reference} {lappend legend "grey: output incl. input" #808080}
	set y [expr {$y0+4}]
	foreach {text colour} $legend {
		$c create text [expr {$x1-4}] $y -anchor ne -font TkSmallCaptionFont -fill $colour -text $text
		incr y 12
	}
}

# The averaged residual over one period (volts per phase bin), with the fundamental's shape dashed
proc distgui::drawResidual {res amp1} {
	set c .dist.res.plot
	if {![winfo exists $c]} return
	$c delete all
	set W $distgui::resW; set H $distgui::resH
	set x0 46; set x1 [expr {$W-8}]; set y0 8; set y1 [expr {$H-20}]
	set ym [expr {($y0+$y1)/2.0}]
	$c create rectangle $x0 $y0 $x1 $y1 -outline #808080
	$c create line $x0 $ym $x1 $ym -fill #d8d8d8
	foreach deg {90 180 270} {
		set x [expr {$x0 + $deg/360.0*($x1-$x0)}]
		$c create line $x $y0 $x $y1 -fill #e4e4e4
		$c create text $x [expr {$y1+9}] -text "$deg\u00b0" -font TkSmallCaptionFont
	}
	if {![llength $res]} return
	set peak [tcl::mathfunc::max {*}[lmap v $res {expr {abs($v)}}]]
	if {$peak <= 0} return
	#a round scale: 1, 2 or 5 times a power of ten
	set e [expr {floor(log10($peak))}]
	set scale [expr {pow(10,$e)}]
	foreach m {1 2 5 10} {if {$m*pow(10,$e) >= $peak} {set scale [expr {$m*pow(10,$e)}]; break}}
	set B [llength $res]
	set pts {}; set ref {}
	set i 0
	foreach v $res {
		set x [expr {$x0 + ($i+0.5)/$B*($x1-$x0)}]
		lappend pts $x [expr {$ym - $v/$scale*($y1-$y0)/2.0}]
		#the fundamental's shape (cosine of the phase), for orientation
		lappend ref $x [expr {$ym - 0.8*cos(2*acos(-1)*($i+0.5)/$B)*($y1-$y0)/2.0}]
		incr i
	}
	$c create line {*}$ref -fill #c8c8c8 -dash {4 3}
	$c create line {*}$pts -fill #2f6fb0
	set unit [expr {$scale >= 1 ? [list $scale V] : ($scale >= 1e-3 ? [list [expr {$scale*1e3}] mV] : [list [expr {$scale*1e6}] uV])}]
	$c create text [expr {$x0-4}] $y0 -anchor ne -text "+[format %g [lindex $unit 0]]" -font TkSmallCaptionFont
	$c create text [expr {$x0-4}] $y1 -anchor se -text "-[format %g [lindex $unit 0]]" -font TkSmallCaptionFont
	$c create text [expr {$x0-4}] $ym -anchor e -text [lindex $unit 1] -font TkSmallCaptionFont
	$c create text [expr {$x1-4}] [expr {$y0+3}] -anchor ne -text "dashed: fundamental (shape only)" -font TkSmallCaptionFont -fill #909090
}

# Writes the results to a CSV file
proc distgui::export {} {
	if {![info exists dist::acc(n)] || $dist::acc(n) == 0} {
		tk_messageBox -parent .dist -icon info -title "Distortion Analyzer" -type ok -message "No results yet."
		return
	}
	set file [tk_getSaveFile -parent .dist -title "Export distortion results" -defaultextension .csv	\
		-filetypes {{"CSV files" {.csv}} {"All files" *}} -initialfile distortion.csv]
	if {$file eq ""} return
	if {[catch {
		set ch [open $file w]
		set r [dist::results]
		set fs $distgui::lastFs
		puts $ch "Distortion Analyzer,[clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]"
		puts $ch "Channel,$distgui::channel"
		puts $ch "Captures,[dict get $r n]"
		puts $ch "Sample rate (S/s),[format %.3f $fs]"
		puts $ch "Frequency (Hz),[format %.4f [expr {[dict get $r w]*$fs/(2*acos(-1))}]]"
		puts $ch "Fundamental (V rms),[format %.6g [expr {abs([dict get $r amp1])/sqrt(2)}]]"
		puts $ch "THD (dB),[distgui::db [dict get $r thd]]"
		puts $ch "THD+N (dB),[distgui::db [dict get $r thdn]],$distgui::thdnText"
		puts $ch "Noise without harmonics (dB),[distgui::db [dict get $r noise]]"
		if {$distgui::reference} {
			set rp [dist::resultsPair]
			lassign [dict get $rp gain] gr gi
			puts $ch "Circuit gain,[format %.6g [expr {hypot($gr,$gi)}]],phase (deg),[format %.2f [expr {atan2($gi,$gr)*180/acos(-1)}]]"
			puts $ch "Circuit THD (dB),[distgui::db [dict get $rp thd]]"
			puts $ch ""
			puts $ch "Harmonic,Circuit (dB),Noise (dB),Output (dB),Input (dB)"
			foreach out [dict get $r h] dev [dict get $rp h] src [dict get $rp source] {
				if {$out eq "" || $dev eq ""} continue
				puts $ch [format "%d,%.2f,%.2f,%.2f,%.2f" [lindex $dev 0] [lindex $dev 1] [lindex $dev 2] [lindex $out 1] [lindex $src 1]]
			}
		} else {
			puts $ch ""
			puts $ch "Harmonic,Level (dB),Noise (dB),Power average (dB),Phase (deg)"
			foreach h [dict get $r h] ph [dict get $r phase] {
				puts $ch [format "%d,%.2f,%.2f,%.2f,%.1f" {*}$h [expr {$ph*180/acos(-1)}]]
			}
		}
		puts $ch ""
		puts $ch "Phase (deg),Residual (V)"
		set B [llength [dict get $r residual]]
		set i 0
		foreach v [dict get $r residual] {
			puts $ch [format "%.2f,%.6g" [expr {($i+0.5)*360.0/$B}] $v]
			incr i
		}
		close $ch
	} msg]} {
		catch {close $ch}
		tk_messageBox -parent .dist -icon error -title "Distortion Analyzer" -type ok -message "Could not write $file:\n$msg"
	}
}
