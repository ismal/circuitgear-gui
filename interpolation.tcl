#File: interpolation.tcl
#Syscomp CircuitGear Graphic User Interface
#Interpolation Routines

#JG
#Copyright 2014 Syscomp Electronic Design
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

#Sin(x)/x interpolation of the scope traces (View -> Sin(x)/x Interpolation, ::interpEnable).
#
#Without it the trace is a straight line from sample to sample: a 300 kHz sine at 1 MS/s, 3.3
#samples per period, is drawn as a zigzag.  The CGM-101's input is -3 dB at 200 kHz and -9.5 dB at
#480 kHz, so almost everything that reaches the A/D converter is below half the sample rate.
#Such a signal is completely fixed by its samples, and the curve between them follows from the
#sampling theorem: the sum of sin(x)/x pulses centred on the samples.  The sum is cut to 16 samples
#on each side, with a Lanczos window, and each set of weights is scaled to add up to 1 (a constant
#stays exact).  Error for a sine, in % of its amplitude: 0.05 up to 0.2 of the sample rate, 0.14
#up to 0.4, 2.3 at 0.45 (straight lines: 19, 69 and 84).  Content above half the sample rate (a sharp edge sampled slowly, or harmonics above
#500 kHz) can't be recovered: it shows as ripple next to the edge.  This is why it can be turned off.
#
#Used by display::plotData, only for the samples on the screen and only when they are more than
#2 pixels apart (closer than that there is nothing to fill in).

namespace eval interpolation {
	#Samples used on each side of an interpolated point
	variable taps 16
	#Weights per upsampling factor L: kernels(L) is a list of L rows (point at sample n + p/L,
	#p = 0..L-1), each with the 2*taps weights for samples n-taps+1 .. n+taps
	variable kernels
}

#Used by FFT.tcl and netalyzer.tcl
set pi [expr {acos(-1.0)}]

# interpolation::weight
#
# Lanczos-windowed sin(x)/x weight of a sample at distance x (in samples) from the point, for a
# kernel of taps samples on each side (default interpolation::taps)
proc interpolation::weight {x {taps ""}} {
	if {$taps eq ""} {set taps $interpolation::taps}
	if {abs($x) < 1e-12} {return 1.0}
	if {abs($x) >= $taps} {return 0.0}
	set px [expr {$::pi*$x}]
	return [expr {sin($px)/$px * sin($px/$taps)/($px/$taps)}]
}

# interpolation::weights
#
# The 2*taps weights for a point at fraction f (0 <= f < 1) after a sample, scaled to add up to 1
# (taps: default interpolation::taps)
proc interpolation::weights {f {taps ""}} {
	if {$taps eq ""} {set taps $interpolation::taps}
	set row {}
	set sum 0.0
	for {set k [expr {1-$taps}]} {$k <= $taps} {incr k} {
		set w [interpolation::weight [expr {$f-$k}] $taps]
		lappend row $w
		set sum [expr {$sum+$w}]
	}
	return [lmap w $row {expr {$w/$sum}}]
}

# interpolation::kernel
#
# Weights for the L points per sample (cached)
proc interpolation::kernel {L} {
	variable kernels
	if {![info exists kernels($L)]} {
		set rows {}
		for {set p 0} {$p < $L} {incr p} {lappend rows [interpolation::weights [expr {double($p)/$L}]]}
		set kernels($L) $rows
	}
	return $kernels($L)
}

# interpolation::valueAt
#
# Interpolated value of the list values at sample position t (fractional).  Samples beyond the ends
# of the list are taken equal to the first or last one.  row: the weights for t's fraction, if
# already known (their number sets the kernel length)
proc interpolation::valueAt {values t {row ""}} {
	set n [expr {int(floor($t))}]
	if {$row eq ""} {set row [interpolation::weights [expr {$t-$n}]]}
	set taps [expr {[llength $row]/2}]
	set last [expr {[llength $values]-1}]
	set y 0.0
	set i [expr {$n-$taps+1}]
	foreach w $row {
		set j [expr {$i < 0 ? 0 : ($i > $last ? $last : $i)}]
		set y [expr {$y + $w*[lindex $values $j]}]
		incr i
	}
	return $y
}

# interpolation::points
#
# Sample positions and interpolated values from tFrom to tTo (fractional sample positions, within
# the list): both ends, and every 1/L of a sample in between.  Returns {positions valueLists}, one
# value list per list in valueLists (the channels share the positions and the weights).
proc interpolation::points {valueLists tFrom tTo L} {
	set rows [interpolation::kernel $L]
	set ts [list $tFrom]
	set out {}
	foreach values $valueLists {lappend out [list [interpolation::valueAt $values $tFrom]]}
	set j [expr {int(floor($tFrom*$L))+1}]
	while {1} {
		set t [expr {double($j)/$L}]
		if {$t >= $tTo - 1e-9} break
		#Tcl's integer division rounds down, also below 0
		set row [lindex $rows [expr {$j - ($j/$L)*$L}]]
		lappend ts $t
		set k 0
		foreach values $valueLists {
			lset out $k end+1 [interpolation::valueAt $values $t $row]
			incr k
		}
		incr j
	}
	if {$tTo > $tFrom} {
		lappend ts $tTo
		set k 0
		foreach values $valueLists {
			lset out $k end+1 [interpolation::valueAt $values $tTo]
			incr k
		}
	}
	return [list $ts $out]
}
