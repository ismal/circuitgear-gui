#File: math.tcl
#Syscomp CircuitGear
#Waveform Math Toolbox

#JG
#Copyright 2009 Syscomp Electronic Design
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

.menubar.tools.toolsMenu add command	\
	-label "Math Toolbox"	\
	-command {math::showMath}
.menubar.tools.toolsMenu add separator

namespace eval math {

set mathEnabled 0
set mathMode add

set mathHeader [image create photo -file "$images/Math.gif"]
set mathImage [image create photo -file "$images/m1V.gif"]

set verticalBoxM 1.0
set verticalIndexM 7

set mathImages [image create photo -file "$images/m5mV.gif"]
lappend mathImages [image create photo -file "$images/m10mV.gif"]
lappend mathImages [image create photo -file "$images/m20mV.gif"]
lappend mathImages [image create photo -file "$images/m50mV.gif"]
lappend mathImages [image create photo -file "$images/m100mV.gif"]
lappend mathImages [image create photo -file "$images/m200mV.gif"]
lappend mathImages [image create photo -file "$images/m500mV.gif"]
lappend mathImages [image create photo -file "$images/m1V.gif"]
lappend mathImages [image create photo -file "$images/m2V.gif"]
lappend mathImages [image create photo -file "$images/m5V.gif"]
lappend mathImages [image create photo -file "$images/m10V.gif"]
lappend mathImages [image create photo -file "$images/m20V.gif"]
lappend mathImages [image create photo -file "$images/m50V.gif"]

}

proc math::showMath {} {
	
	if $math::mathEnabled {wm deiconify .math; raise .math; focus .math; return}
	
	toplevel .math
	wm title .math "Math Toolbox"
	wm resizable .math 0 0
	bind .math <Destroy> {math::hideMath}
	
	label .math.title -image $math::mathHeader
	
	frame .math.mode	\
		-relief groove	\
		-borderwidth 2
	
	radiobutton .math.mode.add		\
		-text "Add: A + B"	\
		-variable math::mathMode	\
		-value add

	radiobutton .math.mode.subtract		\
		-text "Subtract: A - B"		\
		-variable math::mathMode	\
		-value subtract
		
	radiobutton .math.mode.multiply	\
		-text "Multiply: A * B"		\
		-variable math::mathMode		\
		-value multiply

	grid .math.mode.add -row 0 -column 0
	grid .math.mode.subtract -row 1 -column 0
	grid .math.mode.multiply -row 2 -column 0
	
	frame .math.mag	\
		-relief groove	\
		-borderwidth 2
		
	button .math.mag.zoomOut	\
		-image $vertical::zoomOutImage	\
		-command {math::adjustMath out}
		
	button .math.mag.zoomIn	\
		-image $vertical::zoomInImage	\
		-command {math::adjustMath in}
		
	label .math.mag.sensitivity -image $math::mathImage
	
	grid .math.mag.zoomOut -row 0 -column 0
	grid .math.mag.sensitivity -row 0 -column 1
	grid .math.mag.zoomIn -row 0 -column 2
	
	grid .math.title -row 0 -column 0
	grid .math.mode -row 1 -column 0
	grid .math.mag -row 2 -column 0
	
	#grid .measurements.auto.mathLabel -row 1 -column 3
	#grid .measurements.auto.freqMath -row 2 -column 3
	#grid .measurements.auto.periodMath -row 3 -column 3
	#grid .measurements.auto.averageMath -row 4 -column 3
	#grid .measurements.auto.maxMath -row 5 -column 3
	#grid .measurements.auto.minMath -row 6 -column 3
	#grid .measurements.auto.pkPkMath -row 7 -column 3
	#grid .measurements.auto.rmsMath -row 8 -column 3
	
	set math::mathEnabled 1
}

proc math::hideMath {} {
	
	#Get the path to the scope widgets
	set scopePath [display::getDisplayPath]
	
	$scopePath.display delete math
	
	#grid remove .measurements.auto.mathLabel
	#grid remove .measurements.auto.freqMath
	#grid remove .measurements.auto.periodMath
	#grid remove .measurements.auto.averageMath
	#grid remove .measurements.auto.maxMath
	#grid remove .measurements.auto.minMath
	#grid remove .measurements.auto.pkPkMath
	#grid remove .measurements.auto.rmsMath
	
	set math::mathEnabled 0
}

proc math::updateMath {} {

	if {!$math::mathEnabled} {
		return
	}

	#Get the path to the scope widgets
	set scopePath [display::getDisplayPath]

	$scopePath.display delete math
	
	#set dataA [lindex $export::exportData 0]
	set dataA [lindex $scope::scopeData 0]
	#set dataB [lindex $export::exportData 1]
	set dataB [lindex $scope::scopeData 1]
	#set stepA [lindex $export::exportData 2]
	set stepA [vertical::getStepSize A]
	#set stepB [lindex $export::exportData 3]
	set stepB [vertical::getStepSize B]
	
	set mathData {}
	
	#Compute the real life voltage for the A/D readings
	set voltageA [display::captureVoltages $dataA A]
	set voltageB [display::captureVoltages $dataB B]
	
	switch $math::mathMode {
		"add" {
			foreach datumA $voltageA datumB $voltageB {
				lappend mathData [expr {$datumA + $datumB}]
			}
		} "subtract" {
			foreach datumA $voltageA datumB $voltageB {
				lappend mathData [expr {$datumA - $datumB}]
			}
		} "multiply" {
			foreach datumA $voltageA datumB $voltageB {
				lappend mathData [expr {$datumA * $datumB}]
			}
		}
	}
	
	#Same sample-to-screen mapping as traces A and B (display::sampleMapping), so the math trace
	#lines up with them; points exactly on the left and right borders are interpolated
	lassign [display::sampleMapping] x0 dx
	set displayHeight [expr {$display::yAxisEnd-$display::yAxisStart}]
	set plotData {}

	#Sin(x)/x interpolation, as display::plotData does for A and B (same condition, same points).
	#A and B are interpolated and then combined, not the math samples: for Multiply the product
	#has up to twice the bandwidth of A and B and its samples alone can't define the curve.
	if {$::interpEnable && ($dx > 2.0) && ([llength $voltageA] > 1) && ([llength $voltageA] == [llength $voltageB])} {
		set tFrom [expr {max(0.0, ($display::xAxisStart-$x0)/$dx)}]
		set tTo [expr {min([llength $voltageA]-1.0, ($display::xAxisEnd-$x0)/$dx)}]
		if {$tTo > $tFrom} {
			if {[llength $display::interpCache]} {
				#The points display::plotData just computed for traces A and B (same capture, same
				#positions), in input volts: no need to interpolate again
				lassign $display::interpCache ts screenA screenB gndA gndB
				set valuesA [lmap v $screenA {expr {$v-$gndA}}]
				set valuesB [lmap v $screenB {expr {$v-$gndB}}]
			} else {
				set L [expr {min(16, int(ceil($dx/2.0)))}]
				lassign [interpolation::points [list $voltageA $voltageB] $tFrom $tTo $L] ts values
				lassign $values valuesA valuesB
			}
			foreach t $ts vA $valuesA vB $valuesB {
				switch $math::mathMode {
					"add" {set voltage [expr {$vA + $vB}]}
					"subtract" {set voltage [expr {$vA - $vB}]}
					"multiply" {set voltage [expr {$vA * $vB}]}
				}
				lappend plotData [expr {$x0 + $t*$dx}] \
					[expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($voltage/(10*$math::verticalBoxM))}]
			}
		}
		if {[llength $plotData] >= 4} {
			$scopePath.display create line $plotData -tag math -fill violet
		}
		return
	}


	set prevX ""
	set prevY ""
	set i 0
	foreach voltage $mathData {
		set x [expr {$x0 + $i*$dx}]
		set y [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($voltage/(10*$math::verticalBoxM))}]
		incr i
		if {$x < $display::xAxisStart} {
			set prevX $x
			set prevY $y
			continue
		}
		#First visible sample: start exactly on the left border
		if {($prevX ne "") && ![llength $plotData] && ($x > $display::xAxisStart)} {
			lappend plotData $display::xAxisStart [expr {$prevY + ($y-$prevY)*($display::xAxisStart-$prevX)/($x-$prevX)}]
		}
		if {$x > $display::xAxisEnd} {
			#End exactly on the right border
			if {$prevX ne ""} {
				lappend plotData $display::xAxisEnd [expr {$prevY + ($y-$prevY)*($display::xAxisEnd-$prevX)/($x-$prevX)}]
			}
			break
		}
		lappend plotData $x $y
		set prevX $x
		set prevY $y
	}
	
	#Nothing (or only one point) on screen
	if {[llength $plotData] < 4} {return}
	
	$scopePath.display create line	\
		$plotData		\
		-tag math		\
		-fill violet
}

proc math::adjustMath {direction} {
	
	switch $direction {
		"in" {
			set math::verticalIndexM [expr {$math::verticalIndexM - 1}]
		} "out" {
			set math::verticalIndexM [expr {$math::verticalIndexM + 1}]
		}
	}
	
	if { $math::verticalIndexM < 0} { set math::verticalIndexM 0 }
	if { $math::verticalIndexM > 12} { set math::verticalIndexM 12 }
	
	switch $math::verticalIndexM {
		0 {
			set math::verticalBoxM 0.005
			set math::mathImage [lindex $math::mathImages 0]
		} 1 {
			set math::verticalBoxM 0.01
			set math::mathImage [lindex $math::mathImages 1]
		} 2 {
			set math::verticalBoxM 0.02
			set math::mathImage [lindex $math::mathImages 2]
		} 3 {
			set math::verticalBoxM 0.05
			set math::mathImage [lindex $math::mathImages 3]
		} 4 {
			set math::verticalBoxM 0.1
			set math::mathImage [lindex $math::mathImages 4]
		} 5 {
			set math::verticalBoxM 0.2
			set math::mathImage [lindex $math::mathImages 5]
		} 6 {
			set math::verticalBoxM 0.5
			set math::mathImage [lindex $math::mathImages 6]
		} 7 {
			set math::verticalBoxM 1.0
			set math::mathImage [lindex $math::mathImages 7]
		} 8 {
			set math::verticalBoxM 2.0
			set math::mathImage [lindex $math::mathImages 8]
		} 9 {
			set math::verticalBoxM 5.0
			set math::mathImage [lindex $math::mathImages 9]
		} 10 {
			set math::verticalBoxM 10.0
			set math::mathImage [lindex $math::mathImages 10]
		} 11 {
			set math::verticalBoxM 20.0
			set math::mathImage [lindex $math::mathImages 11]
		} 12 {
			set math::verticalBoxM 50.0
			set math::mathImage [lindex $math::mathImages 12]
		}
	}
	
	.math.mag.sensitivity configure -image $math::mathImage
	
}


