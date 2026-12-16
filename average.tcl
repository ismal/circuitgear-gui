#File: average.tcl
#Syscomp USB Oscilloscope GUI
#Scope Display Persistence Averaging Package

#MG
#Copyright 2015 Syscomp Electronic Design
#www.syscompdesign.com
#Modified in 2026 by the contributors to https://github.com/ismal/circuitgear-gui
#(CircuitGear 2.16 BOFFIN mod); the changes are described in Changes.txt.

#This program is free software; you can redistribute it and/or
#modify it under the terms of the GNU General Public License as
#published by the Free Software Foundation; either version 2 of
#the License, or (at your option) any later verison.
#
#This program is distributed in the hope that it will be useful, but
#WITHOUT ANY WARRANTY; without even the implied warranty of
#MECHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See
#the GNU General Public License for more details.
#
#You should have received a copy of the GNU General Public License
#along with this program; if not, write to the Free Software
#Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA 02110-1301
#USA


package provide average 1.0

namespace eval average {

	variable chA [list]
	variable chB [list]
	variable averageDataA [list]
	variable averageDataB [list]
	variable levelsOfAverage Off

	#used to hold off restarting the averaging after clearing to flush stale data
	variable averageStale 0
	
}

# average::updateAverage
#
# Digital Average.  Each frame (a list x0 y0 x1 y1 ... in screen coordinates, as display::plotData
# makes it) is placed on a fixed grid of x positions with the sample spacing, and every grid point
# is averaged over the last levelsOfAverage frames that reach it (running sums with a count per
# point).  The grid is anchored on the trigger point; the trigger alignment moves the samples by a
# fraction of a sample from frame to frame, so each frame is resampled onto the grid from its
# samples with the sin(x)/x kernel (by straight lines between its points only for a frame whose
# points don't match the grid).  (The average used to add up points by their index: when the jitter correction made
# a frame one point longer or shorter the whole history was thrown away, and points at the same
# index were not at the same x anyway.)
proc average::updateAverage {plotDataA plotDataB} {

	if {$average::levelsOfAverage == "Off" || $average::averageStale} {
		average::resetChannel A
		average::resetChannel B
		set average::averageStale 0
		set plotA $plotDataA
		set plotB $plotDataB
	} else {
		set plotA [average::averageChannel A $plotDataA $vertical::enableA]
		set plotB [average::averageChannel B $plotDataB $vertical::enableB]
	}

	average::plotAverage $plotA $plotB
}

# average::resetChannel
#
# Forgets the averaging history of channel A or B
proc average::resetChannel {ch} {
	variable grid
	variable frames
	variable sums
	variable counts
	set grid($ch) {}
	set frames($ch) {}
	set sums($ch) {}
	set counts($ch) {}
	#The old names, kept empty
	set average::ch$ch {}
	set average::averageData$ch [list]
}

# average::averageChannel
#
# Adds a frame of channel ch to its average and returns the averaged trace (or the frame itself
# when it can't be averaged).
proc average::averageChannel {ch plot enabled} {
	variable grid
	variable frames
	variable sums
	variable counts

	if {!$enabled} {
		average::resetChannel $ch
		return $plot
	}
	#The sample spacing from two points that are samples (the first and last may be interpolated
	#border points)
	if {[llength $plot] < 8} {return $plot}
	set dx [expr {[lindex $plot 4]-[lindex $plot 2]}]
	if {$dx <= 0} {return $plot}
	set xStart $display::xAxisStart
	set xEnd $display::xAxisEnd
	#Grid points: x0 + k*dx, k = 0..last, one sample apart and anchored on the trigger point, which
	#stays put on the screen; the samples themselves move by a fraction of a sample from frame to
	#frame (the trace is aligned on the exact trigger crossing), so each frame is resampled
	set xb [expr {($xEnd-$xStart)*$cursor::timeRatio + $xStart}]
	set x0 [expr {$xb - floor(($xb-$xStart)/$dx + 1e-6)*$dx}]
	set last [expr {int(floor(($xEnd-$x0)/$dx + 1e-6))}]
	if {$last < 1} {return $plot}

	#Start again when the grid changes (timebase, display size, interpolation, trigger position)
	set key [list [format %.3f $x0] [format %.6f $dx] $last]
	if {![info exists grid($ch)] || ($grid($ch) ne $key)} {
		average::resetChannel $ch
		set grid($ch) $key
		set sums($ch) [lrepeat [expr {$last+1}] 0.0]
		set counts($ch) [lrepeat [expr {$last+1}] 0]
	}

	#Resample the frame on the grid ("" where it has no data)
	set n [expr {[llength $plot]/2}]
	set xFirst [lindex $plot 0]
	set xLast [lindex $plot end-1]
	set eps [expr {$dx*1e-3}]
	#Every grid point is computed from the samples of the capture with the sin(x)/x kernel of
	#interpolation.tcl, whether the frame's points are the samples themselves (Sin(x)/x off, or
	#samples 2 pixels apart or less) or Sin(x)/x points L per sample.  Straight lines between the
	#frame's points low-passed the average: each frame sits a random fraction of a point off the
	#grid, and averaging straight-line resampling over that fraction is a triangle filter.  On the
	#samples at 1 MS/s the averaged trace was 3% too small at 100 kHz, 12.5% at 200 kHz and 27% at
	#300 kHz; on the Sin(x)/x points (half a sample apart at 20 us/div) 3% at 200 kHz, 7% at 300 kHz
	#and 12% at 400 kHz.  The fraction repeats every L grid points: L rows of weights.
	#8 samples on each side (drawing uses 16): within 0.5% up to 0.35 of the sample rate and 1.1%
	#at 0.4 (the input is 7.7 dB down at 400 kHz anyway), at half the time.
	set raw 0
	lassign $display::frameSamples interp sx0 sdx screenA screenB boxA boxB L
	if {$L eq ""} {set L 1}
	if {($L >= 1) && (abs($sdx/$L-$dx) < $eps)} {
		set raw 1
		if {$ch eq "A"} {
			set values $screenA
			set box $boxA
		} else {
			set values $screenB
			set box $boxB
		}
		set H [expr {$display::yAxisEnd-$display::yAxisStart}]
		set mid [expr {$H/2.0+$display::yAxisStart}]
		#Grid point k = q*L + p is at sample position t0 + k/L: sample n0 + q + off(p) plus the
		#fraction frac(p), with f + p/L = off(p) + frac(p)
		set t0 [expr {($x0-$sx0)/$sdx}]
		set f [expr {$t0-floor($t0)}]
		set n0 [expr {int(round($t0-$f))}]
		set taps 8
		set offs {}
		set fracs {}
		set rows {}
		for {set p 0} {$p < $L} {incr p} {
			set g [expr {$f + double($p)/$L}]
			set off [expr {int(floor($g))}]
			lappend offs $off
			lappend fracs [expr {$g-$off}]
			lappend rows [interpolation::weights [expr {$g-$off}] $taps]
		}
		set len [llength $values]
	}
	set j 0
	set row {}
	for {set k 0} {$k <= $last} {incr k} {
		set x [expr {$x0 + $k*$dx}]
		if {($x < $xFirst-$eps) || ($x > $xLast+$eps)} {
			lappend row ""
			continue
		}
		if {$raw} {
			set p [expr {$k % $L}]
			set weights [lindex $rows $p]
			set i [expr {$n0 + $k/$L + [lindex $offs $p]}]
			set lo [expr {$i-$taps+1}]
			set hi [expr {$i+$taps}]
			if {($lo >= 0) && ($hi < $len)} {
				set v 0.0
				foreach w $weights s [lrange $values $lo $hi] {set v [expr {$v+$w*$s}]}
			} else {
				#Near the ends of the capture (valueAt repeats the end samples)
				set v [interpolation::valueAt $values [expr {$i+[lindex $fracs $p]}] $weights]
			}
			lappend row [expr {$mid-$H*$v/$box}]
			continue
		}
		while {($j < $n-2) && ([lindex $plot [expr {2*$j+2}]] < $x-$eps)} {incr j}
		set xa [lindex $plot [expr {2*$j}]]
		set ya [lindex $plot [expr {2*$j+1}]]
		set xc [lindex $plot [expr {2*$j+2}]]
		set yc [lindex $plot [expr {2*$j+3}]]
		if {abs($xc-$xa) < $eps} {
			lappend row $ya
		} else {
			set f [expr {($x-$xa)/($xc-$xa)}]
			if {$f < 0} {set f 0.0} elseif {$f > 1} {set f 1.0}
			lappend row [expr {$ya + $f*($yc-$ya)}]
		}
	}

	#Add it to the running sums, and take out the oldest frame once there are enough
	set s $sums($ch)
	set c $counts($ch)
	set sums($ch) {}
	set counts($ch) {}
	set newS {}
	set newC {}
	foreach y $row sum $s cnt $c {
		if {$y ne ""} {
			set sum [expr {$sum + $y}]
			incr cnt
		}
		lappend newS $sum
		lappend newC $cnt
	}
	lappend frames($ch) $row
	while {[llength $frames($ch)] > $average::levelsOfAverage} {
		set old [lindex $frames($ch) 0]
		set frames($ch) [lrange $frames($ch) 1 end]
		set s $newS
		set c $newC
		set newS {}
		set newC {}
		foreach y $old sum $s cnt $c {
			if {$y ne ""} {
				set sum [expr {$sum - $y}]
				incr cnt -1
			}
			lappend newS $sum
			lappend newC $cnt
		}
	}
	set sums($ch) $newS
	set counts($ch) $newC

	#The averaged trace
	set result {}
	set k 0
	foreach sum $newS cnt $newC {
		if {$cnt > 0} {
			lappend result [expr {$x0 + $k*$dx}] [expr {$sum/double($cnt)}]
		}
		incr k
	}
	if {[llength $result] < 4} {return $plot}
	return $result
}
proc average::plotAverage {averageDataA averageDataB} {

	set scopePath [display::getDisplayPath]

	#Always replace the traces; the persistence display (persist.tcl) keeps the old ones
	$scopePath.display delete waveDataA
	$scopePath.display delete waveDataB
	
	if {$vertical::enableA} {
	    $scopePath.display create line	\
		$averageDataA	\
		-tag waveDataA	\
		-fill $display::channelAColor
	}

	if {$vertical::enableB} {
	    $scopePath.display create line	\
		$averageDataB	\
		-tag waveDataB	\
		-fill $display::channelBColor
	}

}

# average::changeLevelsA / changeLevelsB
#
# The averaging history is restarted through averageStale (average::changeLevels).  The traces
# on screen are left alone: deleting them here wiped the captured waveform on every setting
# change, which in Single-Shot (or Normal mode waiting for a trigger) never came back, and
# undid display::outOfDate's dashed "out of date" look.  The next capture replaces them.
proc average::changeLevelsA {} {

	#set average::chA {}
	#set average::averageDataA [list]
	
}

proc average::changeLevelsB {} {

	#set average::chB {}
	#set average::averageDataB [list]

}

proc average::changeLevels {} {

	set average::averageStale 1
	average::changeLevelsA
	average::changeLevelsB

}

.menubar.scopeView.viewMenu add separator

menu .menubar.scopeView.average -tearoff 0
.menubar.scopeView.average add radiobutton	\
	-label "Off"	\
	-variable average::levelsOfAverage	\
	-value "Off"	\
	-command average::changeLevels
.menubar.scopeView.average add radiobutton	\
	-label "4"	\
	-variable average::levelsOfAverage	\
	-value "4"	\
	-command average::changeLevels
.menubar.scopeView.average add radiobutton	\
	-label "16"	\
	-variable average::levelsOfAverage	\
	-value "16"	\
	-command average::changeLevels
.menubar.scopeView.average add radiobutton	\
	-label "64"	\
	-variable average::levelsOfAverage	\
	-value "64"	\
	-command average::changeLevels
.menubar.scopeView.average add radiobutton	\
	-label "256"	\
	-variable average::levelsOfAverage	\
	-value "256"	\
	-command average::changeLevels
.menubar.scopeView.average add command	\
	-label "Reset"	\
	-command average::changeLevels

.menubar.scopeView.viewMenu add cascade	\
	-menu .menubar.scopeView.average		\
	-label "Digital Average"