#File: display.tcl
#Syscomp CircuitGear Graphic User Interface
#Display Routines

#JG
#Copyright 2010 Syscomp Electronic Design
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

#Procedure Index - display.tcl
#	display::setDisplayPath
#	display::getDisplayPath
#	display::buildDisplay
#	display::buildGraph
#	display::setMode
#	display::resizeDisplay
#	display::moveGripper
#	display::drawAxes
#	display::plotData
#	display::getDisplayHeight
#	display::getDisplayWidth
#	display::outOfDate
#	display::plotScan
#	display::plotStrip
#	display::clearDisplay
#	display::graphPlotX
#	display::xAxisLabels
#	display::xZoom
#	display::xScroll
#	display::xScrollService
#	display::autoScaleX
#	display::autoScrollX
#	display::createGridPopup
#	display::updateScrollMode
#	display::showGraphSettings
#	display::checkGraphLimit
#	display::updateMarker
#	display::toggleXYMode
#	display::plotXY
#	


namespace eval display {

#Scope Display Geometry.  The plot area is 4:3 (wider than high), 10 x 10 divisions: the width
#follows from the height (display::widthForHeight)
set leftMargin 20
set rightMargin 20
set bottomMargin 15
set topMargin 15
set minimumGraphHeight 400
set graphHeight 400
set graphWidth [expr {round(($graphHeight-$topMargin-$bottomMargin)*4/3.0)+$leftMargin+$rightMargin}]
set minimumGraphWidth $graphWidth
set yAxisStart $topMargin
set yAxisEnd [expr {$graphHeight-$bottomMargin}]
set xAxisStart $leftMargin
set xAxisEnd [expr {$graphWidth-$rightMargin}]

#Location to display state information
set stateDisplayX [expr {$xAxisStart + 10}]
set stateDisplayY [expr {$yAxisEnd + 2}]

#Display Widget
set displayPath .

#Sample drawn under the trigger cursor in the latest capture (see display::sampleMapping)
set lastTriggerSample 0
#The latest frame's samples, for Digital Average (set by plotData)
set frameSamples {1}
#How the latest capture was converted: {snapshotA snapshotB samplePeriod} (vertical::conversionSnapshot
#and timebase::getSamplingPeriod as of that capture, set by scope.tcl), for redrawing it
set captureSettings {}
#Whether a setting changed since the latest capture (display::outOfDate): its traces are dashed, and
#a redraw keeps them dashed
set traceStale 0
#The latest frame's Sin(x)/x points {positions valuesA valuesB gndA gndB}, for the math trace; empty
#when the frame wasn't interpolated (set by plotData)
set interpCache {}

#Grid Parameters: an analog CRT look (resetColorDefaults sets the same; color.cfg overrides them).
#axisColor is the border, the centre lines and the ticks
set axisColor "#2c7a57"
set backgroundColor "#06140f"
set xGridColor "#1b5640"
set yGridColor "#1b5640"
set xGridEnabled 1
set yGridEnabled 1

#Trace Colors
set channelAColor yellow
set channelBColor cyan

#Graph Zoom Controls
set zoomInImage [image create photo -file "$::images/ZoomIn.gif"]
set zoomOutImage [image create photo -file "$::images/ZoomOut.gif"]

#Display/Graph State
set displayMode normal

#Graph Display Parameters
set xMin 0
set xStart 0
set xEnd 10
set xSpan 10
set scrollMode autoScroll
set autoScrollEnable 1
set autoScaleEnable 0

#XY Mode
set xyEnable 0

}

#---=== Procedures ===---#

# Manual scrolling or zooming sets scrollMode to "disabled" in several places; untick the Auto
# Scroll / Auto Scale menu items then too (they stayed ticked, and selecting them did nothing)
proc display::scrollModeChanged {args} {
	if {$display::scrollMode eq "disabled"} {
		set display::autoScrollEnable 0
		set display::autoScaleEnable 0
	}
}
trace add variable ::display::scrollMode write display::scrollModeChanged

# display::setDisplayPath
#
# Assigns the widget path for the display widget.
proc display::setDisplayPath {newDisplayPath} {
	variable displayPath
	
	set displayPath $newDisplayPath
}

# display::getDisplayPath
#
# Returns the current widget path for the display widget.
proc display::getDisplayPath {} {
	variable displayPath
	
	return $displayPath
}

# display::buildDisplay
#
# Constructs the scope display widget.  setDisplayPath must be called
# first to set the widget path.
proc display::buildDisplay {} {

	set displayPath [getDisplayPath]
	
	#Scope status bar
	label $displayPath.statusBar	\
		-height -2	\
		-relief groove	\
		-text ""
	
	#Main display canvas
	canvas $displayPath.display	\
		-background $display::backgroundColor	\
		-width $display::graphWidth	\
		-height $display::graphHeight	
	
	#Small handle label for resizing the display	
	label $displayPath.gripper	\
		-image [image create photo -file "$::images/Gripper.gif"]
	
	bind $displayPath.gripper <Button-1> {set display::gripperStart [list %X %Y]}
	bind $displayPath.gripper <B1-Motion> {display::moveGripper %X %Y}
	
	#Create pop-up menus
	cursor::createCursorPopup "$displayPath.display"
	display::createGridPopup "$displayPath.display" normal
	
	#Create ground reference cursors
	cursor::drawChAGndCursor
	cursor::drawChBGndCursor
	
	#Draw the trigger level cursor
	cursor::drawTriggerCursor
	
	#Draw the trigger point cursor
	cursor::drawXCursor
	
}

# display::buildGraph
#
# Builds the widgets for the graph display (strip chart mode).  setDisplayPath must be called
# first to set the display widget path.
proc display::buildGraph {} {

	#Build the widgets for the strip chart graph
	set displayPath [getDisplayPath]
	
	#Main canvas for the graph display
	canvas $displayPath.graph	\
		-background $display::backgroundColor	\
		-width $display::graphWidth	\
		-height $display::graphHeight	\
		-xscrollcommand "$displayPath.xScroll.scroller set"
		
	#Frame to hold the x-axis zoom controls
	frame $displayPath.xScroll
	scrollbar $displayPath.xScroll.scroller	\
		-orient horizontal	\
		-command display::xScroll
	button $displayPath.xScroll.zoomIn	\
		-image $display::zoomInImage	\
		-command {display::xZoom in}
	button $displayPath.xScroll.zoomOut	\
		-image $display::zoomOutImage	\
		-command {display::xZoom out}
	grid $displayPath.xScroll.zoomOut -row 0 -column 0
	grid $displayPath.xScroll.scroller -row 0 -column 1 -sticky we
	grid columnconfig $displayPath.xScroll 1 -weight 1
	grid $displayPath.xScroll.zoomIn -row 0 -column 2
	
	#Create pop-up menus
	cursor::createCursorPopup "$displayPath.graph"
	display::createGridPopup "$displayPath.graph" strip

}

# display::setMode
# 
# Selects the oscilloscope display or the strip chart display.  Places the appropriate widgets
# and calls all procedures necessary to update the display/graph after the change.
proc display::setMode {mode} {
	variable displayMode

	set displayPath [getDisplayPath]

	if {$mode=="strip"} {

		#Remove the sampling display
		grid forget $displayPath.statusBar
		grid forget $displayPath.display
		grid forget $displayPath.gripper
	
		#Show the strip chart display
		grid $displayPath.statusBar -row 0 -column 0 -sticky we
		grid $displayPath.graph -row 1 -column 0
		grid $displayPath.gripper -row 1 -column 0 -sticky se -ipadx 0 -pady 0 -padx 0 -pady 0
		grid $displayPath.xScroll -row 2 -column 0 -sticky we
		
		raise $displayPath.gripper
	
		set displayMode strip
		
		#Redraw any cursors that are enabled
		cursor::drawChAGndCursor
		cursor::drawChBGndCursor
		cursor::reDrawTimeCursors
		cursor::reDrawChACursor
		cursor::reDrawChBCursor
	} else {
		#Remove the strip chart display
		grid forget $displayPath.statusBar
		grid forget $displayPath.graph
		grid forget $displayPath.gripper
		grid forget $displayPath.xScroll
		
		#Show the sampling display
		grid $displayPath.statusBar -row 0 -column 0 -stick we
		grid $displayPath.display -row 1 -column 0
		grid $displayPath.gripper -row 1 -column 0 -sticky se -ipadx 0 -ipady 0 -padx 0 -pady 0
		raise $displayPath.gripper
	
		set displayMode normal
		
		#Redraw any cursors that are enabled
		cursor::drawChAGndCursor
		cursor::drawChBGndCursor
		cursor::reDrawTimeCursors
		cursor::reDrawChACursor
		cursor::reDrawChBCursor
	}
	
	display::drawAxes
}

# display::resizeDisplay
#
# This procedure is a handler for the resize gripper.  It resizes the display and calls
# all necessary procedures to update the graphics on the display.  Input parameters are the
# new width (w) and height (h) of the display.
proc display::resizeDisplay {w h} {
	variable yAxisStart
	variable yAxisEnd
	variable xAxisStart
	variable xAxisEnd
	variable displayMode
	
	
	#Averaging works on screen coordinates: frames drawn at the old size must not be mixed in
	set average::averageStale 1
	
	#Save the new geometry
	set display::graphWidth $w
	set display::graphHeight $h
	
	#Make sure we don't make the graph too small
	if {$display::graphWidth < $display::minimumGraphWidth} {
		set display::graphWidth $display::minimumGraphWidth
	}
	if {$display::graphHeight < $display::minimumGraphHeight} {
		set display::graphHeight $display::minimumGraphHeight
	}
	
	#Keep the plot area 4:3: the width follows from the height
	set display::graphWidth [display::widthForHeight $display::graphHeight]

	#Resize the scope display and the strip chart
	[getDisplayPath].display configure -width $display::graphWidth -height $display::graphHeight
	[getDisplayPath].graph configure -width $display::graphWidth -height $display::graphHeight
	
	#Resize the plot area
	set yAxisEnd [expr {$display::graphHeight-$display::bottomMargin}]
	set newEnd [expr {$display::graphWidth-$display::rightMargin}]
	set deltaWidth [expr {$newEnd-$xAxisEnd}]
	set xAxisEnd $newEnd
	
	#Redraw the axes
	display::drawAxes
	
	#Update the channel reference positions
	cursor::reDrawChAGndCursor
	cursor::reDrawChBGndCursor
	
	#Update the trigger cursor
	cursor::reDrawTriggerCursor
	
	#Update the trigger point cursor
	cursor::reDrawXCursor
	
	#Update the measurement cursors
	cursor::reDrawChACursor
	cursor::reDrawChBCursor
	cursor::reDrawTimeCursors
	
	#Update the x-axis labels in strip chart mode
	if {$display::displayMode=="strip"} {
		display::xScrollService
	}
	
	#Remove the traces drawn at the old size and draw the data again at the new size.  (They used to
	#wait for the next sample update, so a Single-Shot capture or a stopped strip chart vanished.)
	display::clearDisplay
	if {$display::displayMode=="strip"} {
		if {$scope::stripSample > 0} {
			catch {display::plotStrip}
		}
	} elseif {($::opMode eq "CircuitGear") && ($timebase::timebaseMode eq "normal") && ([llength [lindex $scope::scopeData 0]] > 1)} {
		catch {display::plotData 1}
		catch {math::updateMath}
	}

}

# display::widthForHeight
#
# The display width for a display height h that makes the plot area (inside the margins) 4:3
proc display::widthForHeight {h} {
	expr {round(($h-$display::topMargin-$display::bottomMargin)*4/3.0)+$display::leftMargin+$display::rightMargin}
}

# display::moveGripper
#
# Service routine called when the user grabs and drags the display resize gripper.  Calculates
# the change in the size of the display and calls the resizeDisplay procedure.
proc display::moveGripper {x y} {

	#Pull the last x,y coordinates
	set prevX [lindex $display::gripperStart 0]
	set prevY [lindex $display::gripperStart 1]
	
	#Calculate the change in position of the gripper
	set deltaX [expr {$x-$prevX}]
	set deltaY [expr {$y-$prevY}]

	#Resize the graph area
	display::resizeDisplay [expr {$display::graphWidth+$deltaX}] [expr {$display::graphHeight+$deltaY}]
	
	#Store the current gripper position for next time
	set display::gripperStart [list $x $y]
	
}

# display::drawAxes
#
# Draws (or redraws) the axes on the scope display.
proc display::drawAxes {} {
	variable displayMode

	#Get the widget paths for the scope display and strip chart display
	set displayPath [display::getDisplayPath]
	if {$displayMode == "normal"} {
		set displayPath "$displayPath.display"
	} else {
		set displayPath "$displayPath.graph"
	}
	
	#The border and graticule are painted into one transparent image instead of ~260 line items:
	#Tk redraws every item under a changed trace, so as items they cost about 5 ms per capture
	#(measured: 0.8 ms as one image).  Old line items (tags axis, xAxisGrid, yAxisGrid) are removed.
	$displayPath delete axis
	$displayPath delete xAxisGrid
	$displayPath delete yAxisGrid

	#Pixel positions: the border at x0..x1 and y0..y1 (both included)
	set x0 [expr {round($display::xAxisStart)}]; set x1 [expr {round($display::xAxisEnd)}]
	set y0 [expr {round($display::yAxisStart)}]; set y1 [expr {round($display::yAxisEnd)}]
	set w [expr {$x1-$x0}]; set h [expr {$y1-$y0}]
	set xc [expr {round($x0+$w/2.0)}]; set yc [expr {round($y0+$h/2.0)}]
	#Tick length: on each side of the centre lines, and inward from the edges
	set tick [expr {max(3, round($h/100.0))}]
	#Centre lines and ticks in the border colour, unless that can't be told from the background (a
	#color.cfg saved by an older version often has border = background, when the border colour drew
	#only the border): then in the grid colour, or failing that black or white
	set cx [display::visibleColor $display::axisColor $display::xGridColor]
	set cy [display::visibleColor $display::axisColor $display::yGridColor]

	set img [display::gridImage $displayPath [expr {$x1+1}] [expr {$y1+1}]]
	#put -to x1 y1 x2 y2 fills columns x1..x2-1 and rows y1..y2-1
	#Vertical division lines, the vertical centre line and the ticks along the time axis
	if {$display::xGridEnabled} {
		for {set i 1} {$i < 10} {incr i} {
			if {$i == 5} continue
			set x [expr {round($x0 + ($i/10.0)*$w)}]
			display::gridPut $img $display::xGridColor $x $y0 [expr {$x+1}] [expr {$y1+1}]
		}
		display::gridPut $img $cx $xc $y0 [expr {$xc+1}] [expr {$y1+1}]
		for {set i 1} {$i < 50} {incr i} {
			if {$i % 5 == 0} continue
			set x [expr {round($x0 + $w/50.0*$i)}]
			foreach {ya yb} [list [expr {$yc-$tick}] [expr {$yc+$tick+1}] $y0 [expr {$y0+$tick}]	\
					[expr {$y1-$tick+1}] [expr {$y1+1}]] {
				display::gridPut $img $cx $x $ya [expr {$x+1}] $yb
			}
		}
	}
	#Horizontal division lines, the horizontal centre line and the ticks along the volts axis
	if {$display::yGridEnabled} {
		for {set i 1} {$i < 10} {incr i} {
			if {$i == 5} continue
			set y [expr {round($y0 + ($i/10.0)*$h)}]
			display::gridPut $img $display::yGridColor $x0 $y [expr {$x1+1}] [expr {$y+1}]
		}
		display::gridPut $img $cy $x0 $yc [expr {$x1+1}] [expr {$yc+1}]
		for {set i 1} {$i < 50} {incr i} {
			if {$i % 5 == 0} continue
			set y [expr {round($y0 + $h/50.0*$i)}]
			foreach {xa xb} [list [expr {$xc-$tick}] [expr {$xc+$tick+1}] $x0 [expr {$x0+$tick}]	\
					[expr {$x1-$tick+1}] [expr {$x1+1}]] {
				display::gridPut $img $cy $xa $y $xb [expr {$y+1}]
			}
		}
	}
	#The border last, over the line ends
	display::gridPut $img $display::axisColor $x0 $y0 [expr {$x1+1}] [expr {$y0+1}]
	display::gridPut $img $display::axisColor $x0 $y1 [expr {$x1+1}] [expr {$y1+1}]
	display::gridPut $img $display::axisColor $x0 $y0 [expr {$x0+1}] [expr {$y1+1}]
	display::gridPut $img $display::axisColor $x1 $y0 [expr {$x1+1}] [expr {$y1+1}]

	$displayPath create image 0 0 -anchor nw -image $img -tag axis
	#Keep the graticule under the traces and cursors that are already drawn, but over the
	#infinite-persistence image, which is opaque and must stay the lowest item (nothing happens
	#when there is no such image)
	$displayPath lower axis
	$displayPath lower persistImage

}

# display::gridPut
#
# Paints one rectangle of the graticule image; an empty or unknown colour paints nothing (as a
# canvas line with -fill "" drew nothing).  The colour goes in as #rrggbb: photo put reads its
# data as a list of rows of colours, so a name with a space, such as "slate gray" (the original
# release's grid colour, still in older color.cfg files), would be taken apart.
proc display::gridPut {img color x1 y1 x2 y2} {
	variable photoColors
	if {$color eq ""} return
	if {![info exists photoColors($color)]} {
		if {[catch {winfo rgb . $color} rgb]} {
			set photoColors($color) ""
		} else {
			lassign $rgb r g b
			set photoColors($color) [format #%02x%02x%02x [expr {$r/257}] [expr {$g/257}] [expr {$b/257}]]
		}
	}
	if {$photoColors($color) eq ""} return
	catch {$img put $photoColors($color) -to $x1 $y1 $x2 $y2}
}

# display::gridImage
#
# The (cleared) graticule image of a canvas, width x height pixels: one per canvas, reused
proc display::gridImage {canvas width height} {
	variable gridImages
	if {![info exists gridImages($canvas)] || ($gridImages($canvas) ni [image names])} {
		set gridImages($canvas) [image create photo]
	}
	set img $gridImages($canvas)
	$img blank
	$img configure -width $width -height $height
	return $img
}

# display::plotData
#
# This procedure plots the A and B traces on the oscilloscope display using the data currently stored in the 
# scope::scopeData array.
proc display::triggerCrossing {dataA dataB center} {
	#Where the trigger source trace first crosses the trigger level in the trigger direction, from
	#just before the buffer centre on, in samples of the capture, with the fraction found by
	#straight-line interpolation between the two samples on either side.
	#Measured on a CGM-101: the edge lands after the centre, by 1 to 8 samples for a fast edge and
	#by 20 to 30 samples for a 1 kHz sine at 250 kS/s (the comparators fire at the far side of the
	#hysteresis band, after a delay).  With a narrow hysteresis band (H 15 15 or less) the
	#hardware also fires on the wrong slope, right when it arms, in about 70% of the captures;
	#the first right-slope crossing is then about half a period later, and aligning on it keeps
	#the trace still.  The search goes as far as the samples on the screen allow, so the right
	#side of the screen stays filled.
	#Returns "" when the trace does not cross the level there.
	set ch [string toupper $trigger::triggerSource]
	set data [expr {$ch eq "A" ? $dataA : $dataB}]
	set level [vertical::voltageToSample $cursor::triggerVoltage $ch]
	#Samples get smaller as the voltage rises; the other way round on an inverted channel
	set rising [expr {($trigger::triggerSlope eq "rising") != [set vertical::invert$ch]}]
	#Samples on the screen right of the trigger cursor
	set onScreen [expr {10.0*$timebase::timebaseSetting/($timebase::sampleIncrement*[timebase::getSamplingPeriod])}]
	set right [expr {(1.0-$cursor::timeRatio)*$onScreen}]
	set first [expr {max(1, $center-3)}]
	set last [expr {min([llength $data]-1, max($center+14, int(floor([llength $data]-1-$right))))}]
	#With its own hysteresis h (in A/D steps): a crossing only counts once the trace has been more
	#than h on the far side of the level.  Without it, when the hardware fired on the wrong slope (H
	#below 20) and the signal is small, noise on the wrong slope crossed the level in the trigger
	#direction for one sample and the trace was drawn half a period off (1-3 of 25 captures, 55 mV
	#signal at 10 mV/div; noise 0.75 steps rms).  h is 3 steps (4x the noise), or the hysteresis set
	#for the hardware if that is smaller, so whatever the hardware triggers on can still be aligned.
	set h 3.0
	if {[info exists trigger::triggerLow] && [info exists trigger::triggerHigh]} {
		set h [expr {min(3.0, min($trigger::triggerLow, $trigger::triggerHigh)/2.0)}]
	}
	#u: how far a sample is past the level in the trigger direction (samples get smaller as the voltage
	#rises; the other way round on an inverted channel, which "rising" already includes)
	set sign [expr {$rising ? -1.0 : 1.0}]
	#Which side the trace came from before the search starts: the nearest sample outside the band
	set armed 0
	for {set i [expr {$first-1}]} {$i >= 0} {incr i -1} {
		set x [lindex $data $i]
		if {$x eq ""} continue
		set u [expr {$sign*($x-$level)}]
		if {$u < -$h} {set armed 1; break}
		if {$u > $h} break
	}
	for {set i $first} {$i <= $last} {incr i} {
		set prev [lindex $data [expr {$i-1}]]
		set cur [lindex $data $i]
		if {$prev eq "" || $cur eq ""} continue
		set uPrev [expr {$sign*($prev-$level)}]
		set uCur [expr {$sign*($cur-$level)}]
		if {!$armed} {
			if {$uCur < -$h} {set armed 1}
			continue
		}
		#The sample after it must be past the level too: about 1 capture in 40 has a one-sample spike
		#of 5 A/D steps or more (once 22), and one next to the level on the wrong slope was taken
		#for the edge
		set next [lindex $data [expr {$i+1}]]
		if {($uPrev < 0) && ($uCur >= 0) && (($next eq "") || ($sign*($next-$level) >= 0))} {
			return [expr {$i-1 + $uPrev/($uPrev-$uCur)}]
		}
	}
	return ""
}

#redraw: 1 when the latest capture is drawn again (resize, Sin(x)/x toggle) rather than a new one.
#It is then converted with the settings it was captured with (display::captureVoltages and
#capturePeriod), placed on the current screen scale and ground markers, keeps its trigger alignment,
#and stays dashed when a setting changed since (display::outOfDate).  Converting it with the current
#settings drew it 10 times too large or small after V/div crossed the attenuator step (0.2 / 0.5
#V/div), at the wrong time scale after a timebase change, and solid as if it were up to date.
proc display::plotData {{redraw 0}} {

	#Filled again below if this frame is interpolated
	set display::interpCache {}

	#Get the current scope data
	set dataA [lindex $scope::scopeData 0]
	set dataB [lindex $scope::scopeData 1]
		
	#The trigger point is mid-way through the sample buffer, in samples of the capture.  On a
	#triggered capture it is moved to where the trace really crosses the trigger level, to a
	#fraction of a sample (display::triggerCrossing): the hardware can only trigger on whole
	#samples, which made the trace jump sideways by up to a sample from one capture to the next.
	set triggerSample [expr {$scope::sampleDepth/2}]
	if {$redraw} {
		#Where the capture was aligned when it came in (the trigger settings may have changed since)
		set triggerSample $display::lastTriggerSample
	#At every sample rate: the slow rates (10 ms/div) fire on the wrong slope with H below 20 as well
	#(the original code aligned only below 100 us per sample, for the jitter).  Not with an external
	#trigger: the event is then on the trigger input, and the trigger source channel's crossing of the
	#level cursor has nothing to do with it (the trace would jump to wherever that channel crosses).
	} elseif {(($::deviceType=="mini")||($::deviceType=="sig")) && ($scope::triggerState == 2)
			&& ($trigger::triggerMode ne "External")} {
		set crossing [display::triggerCrossing $dataA $dataB $triggerSample]
		if {$crossing ne ""} {set triggerSample $crossing}
	}
	#The math trace and the cursor measurements use the same sample-to-screen mapping
	#(display::sampleMapping), in samples of the capture
	set display::lastTriggerSample $triggerSample

	set samplePeriod [display::capturePeriod]

	#Create lists for screen points
	set plotDataA {}
	set plotDataB {}

	#Some pre-calculations to speed things up
	set displayHeight [expr {$display::yAxisEnd-$display::yAxisStart}]
	#Screen voltages of all samples, converted once (not sample by sample): input voltage as
	#captured, plus the current ground marker
	set screenA [lmap v [display::captureVoltages $dataA A] {expr {$cursor::chAGndVoltage + $v}}]
	set screenB [lmap v [display::captureVoltages $dataB B] {expr {$cursor::chBGndVoltage + $v}}]
	set boxA [expr {10*[vertical::getBoxSize A]}]
	set boxB [expr {10*[vertical::getBoxSize B]}]
	
	#Determine the spacing between samples
	set displayTime [expr {10.0*$timebase::timebaseSetting}]
	set pixelTime [expr {$displayTime/($display::xAxisEnd-$display::xAxisStart)}]
	
	#Determine the first sample that should appear on the screen
	set firstSample 0
	#Determine the last sample that should appear on the screen
	set lastSample [llength $dataA]
	set rightBorderSample [llength $dataA]
	
	#If the timebase changes during plotting exit gracefully
	if {($firstSample<0)||($lastSample>[llength $dataA])} {return}

	#Sin(x)/x interpolation (View menu, interpolation.tcl): points about 2 pixels apart between the
	#samples on the screen, when the samples are further apart than that
	set dxSample [expr {$timebase::sampleIncrement*$samplePeriod/$pixelTime}]
	set interpolated 0
	if {$::interpEnable && ($dxSample > 2.0) && ([llength $screenA] > 1) && ([llength $screenA] == [llength $screenB])} {
		set xTrigger [expr {($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio+$display::xAxisStart}]
		#Sample positions at the left and right border, kept within the capture
		set tFrom [expr {max(0.0, $triggerSample+($display::xAxisStart-$xTrigger)/$dxSample)}]
		set tTo [expr {min([llength $screenA]-1.0, $triggerSample+($display::xAxisEnd-$xTrigger)/$dxSample)}]
		if {$tTo > $tFrom} {
			set L [expr {min(16, int(ceil($dxSample/2.0)))}]
			lassign [interpolation::points [list $screenA $screenB] $tFrom $tTo $L] ts values
			lassign $values valuesA valuesB
			#For the math trace (math::updateMath), which needs the same points: screen voltage =
			#input voltage + ground marker voltage, and the weights add up to 1
			set display::interpCache [list $ts $valuesA $valuesB $cursor::chAGndVoltage $cursor::chBGndVoltage]
			foreach t $ts vA $valuesA vB $valuesB {
				set x [expr {$xTrigger+($t-$triggerSample)*$dxSample}]
				lappend plotDataA $x [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($vA/$boxA)}]
				lappend plotDataB $x [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($vB/$boxB)}]
			}
			set interpolated 1
		}
	}

	#Straight lines from sample to sample
	if {!$interpolated} {

	#Calculate the index of the sample that should appear immediately to the right of the left border
	#(ceil: floor gave the sample left of it, so the border point was extrapolated from two samples
	#off the screen, and the trace started at a wrong value when the samples are far apart)
	set leftBorderSample [expr {int(ceil($triggerSample-($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio*$pixelTime/($timebase::sampleIncrement*$samplePeriod)))}]
		
	if {$leftBorderSample > 0} {
		#Straight-line interpolation to determine the position of the last samples on the right border of the display
		set x1 [expr {($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio+$display::xAxisStart+($leftBorderSample-1-$triggerSample)*$timebase::sampleIncrement*$samplePeriod/$pixelTime}]
		set x2 [expr {($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio+$display::xAxisStart+($leftBorderSample-$triggerSample)*$timebase::sampleIncrement*$samplePeriod/$pixelTime}]
		#Calculate the border point for channel A
		set y1 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenA [expr {$leftBorderSample-1}]]/$boxA)}]
		set y2 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenA $leftBorderSample]/$boxA)}]
		#Straight line interpolation
		set m [expr {($y2-$y1)/($x2-$x1)}]
		set b [expr {$y1-$m*$x1}]
		set yf [expr {$m*$display::xAxisStart+$b}]
		
		lappend plotDataA $display::xAxisStart
		lappend plotDataA $yf
		
		#Calculate the border point for channel B
		set y1 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenB [expr {$leftBorderSample-1}]]/$boxB)}]
		set y2 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenB $leftBorderSample]/$boxB)}]
		#Straight line interpolation
		set m [expr {($y2-$y1)/($x2-$x1)}]
		set b [expr {$y1-$m*$x1}]
		set yf [expr {$m*$display::xAxisStart+$b}]
		
		lappend plotDataB $display::xAxisStart
		lappend plotDataB $yf
	}
	
	#Convert the bulk of the samples to screen coordinates
	for {set i $firstSample} {$i < $lastSample} {incr i} {

		set x [expr {($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio+$display::xAxisStart+($i-$triggerSample)*$timebase::sampleIncrement*$samplePeriod/$pixelTime}]
			
		if {($x >= $display::xAxisStart) &&  ($x <= $display::xAxisEnd)} {
			
			set y [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenA $i]/$boxA)}]
			lappend plotDataA $x
			lappend plotDataA $y
		
			set y [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenB $i]/$boxB)}]
			lappend plotDataB $x
			lappend plotDataB $y
		}
		
		if {$x >= $display::xAxisEnd} {
			set rightBorderSample $i
			break
		}
	}
	
	if {$rightBorderSample < $lastSample} {
		#Straight-line interpolation to determine the position of the last samples on the right border of the display
		set x1 [expr {($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio+$display::xAxisStart+($rightBorderSample-1-$triggerSample)*$timebase::sampleIncrement*$samplePeriod/$pixelTime}]
		set x2 [expr {($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio+$display::xAxisStart+($rightBorderSample-$triggerSample)*$timebase::sampleIncrement*$samplePeriod/$pixelTime}]
		#Calculate the border point for channel A
		set y1 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenA [expr {$rightBorderSample-1}]]/$boxA)}]
		set y2 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenA $rightBorderSample]/$boxA)}]
		#Straight line interpolation
		set m [expr {($y2-$y1)/($x2-$x1)}]
		set b [expr {$y1-$m*$x1}]
		set yf [expr {$m*$display::xAxisEnd+$b}]
		
		lappend plotDataA $display::xAxisEnd
		lappend plotDataA $yf
		
		#Calculate the border point for channel B
		set y1 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenB [expr {$rightBorderSample-1}]]/$boxB)}]
		set y2 [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $screenB $rightBorderSample]/$boxB)}]
		#Straight line interpolation
		set m [expr {($y2-$y1)/($x2-$x1)}]
		set b [expr {$y1-$m*$x1}]
		set yf [expr {$m*$display::xAxisEnd+$b}]
		
		lappend plotDataB $display::xAxisEnd
		lappend plotDataB $yf
	}

	}

	#For Digital Average (average::averageChannel): whether the frame's points are the samples
	#themselves, the samples with their screen positions (sample i at x0 + i*dxSample), and the
	#Sin(x)/x points per sample (1 when not interpolated)
	set display::frameSamples [list $interpolated \
		[expr {($display::xAxisEnd-$display::xAxisStart)*$cursor::timeRatio+$display::xAxisStart-$triggerSample*$dxSample}] \
		$dxSample $screenA $screenB $boxA $boxB [expr {$interpolated ? $L : 1}]]

	#Display Persistence Service
	persist::updatePersist $plotDataA $plotDataB
	
	#Draw the Traces on the Screen
	#set displayPath [display::getDisplayPath]
	
	#Channel A Trace
	#$displayPath.display delete waveDataA
	#if {$vertical::enableA} {
	#	$displayPath.display create line	\
	#		$plotDataA	\
	#		-tag waveDataA	\
	#		-fill $display::channelAColor
	#}
	
	#Channel B Trace
	#$displayPath.display delete waveDataB
	#if {$vertical::enableB} {
	#	
	#	$displayPath.display create line	\
	#		$plotDataB	\
	#		-tag waveDataB	\
	#		-fill $display::channelBColor
	#}
	
	#Display average service and draw the traces on the screen
	average::updateAverage $plotDataA $plotDataB

	if {!$redraw} {
		set display::traceStale 0
	} elseif {$display::traceStale} {
		set displayPath [getDisplayPath]
		$displayPath.display itemconfigure waveDataA -dash .
		$displayPath.display itemconfigure waveDataB -dash .
	}

}

# display::captureVoltages
#
# Input voltages of samples of channel ch of the latest capture, converted with the settings it was
# captured with (display::captureSettings; the current ones before the first capture)
proc display::captureVoltages {samples ch} {
	set i [expr {$ch eq "A" ? 0 : 1}]
	if {[llength $display::captureSettings] == 3} {
		return [vertical::snapshotVoltages $samples [lindex $display::captureSettings $i]]
	}
	return [vertical::sampleVoltages $samples $ch]
}

# display::capturePeriod
#
# Sample period of the latest capture (display::captureSettings; the current one before the first)
proc display::capturePeriod {} {
	if {[llength $display::captureSettings] == 3} {
		return [lindex $display::captureSettings 2]
	}
	return [timebase::getSamplingPeriod]
}

# display::interpolationChanged
#
# View -> Sin(x)/x Interpolation: draw the current capture and math trace again (a stopped
# Single-Shot capture would otherwise keep the old trace), restart the average, whose grid follows
# the point spacing, and remember the setting for the next start (view.cfg)
proc display::interpolationChanged {} {
	set average::averageStale 1
	if {($display::displayMode ne "strip") && ($::opMode eq "CircuitGear") && ($timebase::timebaseMode eq "normal")
			&& ([llength [lindex $scope::scopeData 0]] > 1)} {
		catch {display::plotData 1}
		catch {math::updateMath}
	}
	display::saveViewSettings
}

# display::saveViewSettings
#
# Writes the View menu settings kept between sessions to view.cfg, next to color.cfg:
# lines of "name value".  An unwritable file only gives a console message.
proc display::saveViewSettings {} {
	if {[catch {
		set fileId [open view.cfg w]
		puts $fileId "interpolation [expr {$::interpEnable ? 1 : 0}]"
		close $fileId
	} msg]} {
		puts "Unable to save view.cfg: $msg"
	}
}

# display::loadViewSettings
#
# Reads view.cfg (see saveViewSettings) at startup; returns the Sin(x)/x Interpolation setting,
# 0 without the file or with a value other than 0 or 1
proc display::loadViewSettings {} {
	set interp 0
	if {![catch {open view.cfg r} fileId]} {
		while {[gets $fileId line] >= 0} {
			if {[string is list $line] && ([llength $line] == 2) && ([lindex $line 0] eq "interpolation")} {
				if {[lindex $line 1] in {0 1}} {
					set interp [lindex $line 1]
				} else {
					puts "view.cfg: ignoring \"$line\""
				}
			}
		}
		close $fileId
	}
	return $interp
}

# display::sampleMapping
#
# Returns {x0 dx}: sample i of the latest capture is drawn at screen x = x0 + i*dx.  plotData puts
# the trigger sample under the trigger cursor (cursor::timeRatio of the way across the graph); the
# math trace and the cursor measurements use the same mapping so they line up with traces A and B.
proc display::sampleMapping {} {
	set width [expr {$display::xAxisEnd-$display::xAxisStart}]
	set pixelTime [expr {10.0*$timebase::timebaseSetting/$width}]
	set dx [expr {$timebase::sampleIncrement*[display::capturePeriod]/$pixelTime}]
	set x0 [expr {$width*$cursor::timeRatio + $display::xAxisStart - $display::lastTriggerSample*$dx}]
	return [list $x0 $dx]
}

# display::getDisplayHeight
#
# Returns the height of the scope display in pixels
proc display::getDisplayHeight {} {

	return [expr {$display::yAxisEnd-$display::yAxisStart}]

}

# display::getDisplayWidth
#
# Returns the width of the scope display in pixels
proc display::getDisplayWidth {} {

	return [expr {$display::xAxisEnd-$display::xAxisStart}]
	
}

# display::outOfDate
#
# Sets the scope display as "out-of-date" by changes the traces from solid lines to dashed lines.
# Used to indicate that a setting or control has been adjusted and the change is not yet reflected
# on the display.
proc display::outOfDate {} {

	set displayPath [getDisplayPath]
	
	$displayPath.display itemconfigure waveDataA -dash .
	$displayPath.display itemconfigure waveDataB -dash .
	set display::traceStale 1

	#Reset the averaging filters
	average::changeLevels
	
}

# display::plotScan
#
# This procedure plots the A and B traces on the oscilloscope display using the data currently stored in the 
# strip chart data array.  The trace is drawn using whatever samples are available, even if they do not stretch
# all the way across the screen.
proc display::plotScan {} {

	#Make sure we have enough data points to draw a line
	if {$scope::stripSample < 2} {return}
	
	#Create some arrays to hold the coordinates for the traces
	set plotDataA {}
	set plotDataB {}
	
	set dataIncr 1
	
	#Some pre-calculations to speed things up
	set displayHeight [expr {$display::yAxisEnd-$display::yAxisStart}]
	set samplePeriod [timebase::getSamplingPeriod]
	
	#Determine the spacing between samples
	set displayTime [expr {10.0*$timebase::timebaseSetting}]
	set pixelTime [expr {$displayTime/($display::xAxisEnd-$display::xAxisStart)}]
	
	#Process all samples in the strip chart recorder array
	for {set i 0} {$i < [llength $scope::stripData]} {set i [expr {$i+$dataIncr}]} {
		set datum [lindex $scope::stripData $i]
		set xT [lindex $datum 1]
		set voltA [lindex $datum 2]
		set voltB [lindex $datum 3]
		
		set x [expr {$xT*1.0/$pixelTime+$display::xAxisStart}]
		set yA [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($voltA/(10*[vertical::getBoxSize A]))}]
		set yB [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($voltB/(10*[vertical::getBoxSize B]))}]
	
		lappend plotDataA $x $yA
		lappend plotDataB $x $yB
	}

	#Make sure the timebase setting display is up to date
	#timebase::updateIndicator
	
	#Plot the traces on the screen
	set displayPath [display::getDisplayPath]
	
	#Channel A trace
	$displayPath.display delete waveDataA
	if {$vertical::enableA} {
		$displayPath.display create line	\
			$plotDataA	\
			-tag waveDataA	\
			-fill $display::channelAColor
	}
	
	#Channel B trace
	$displayPath.display delete waveDataB
	if {$vertical::enableB} {
		
		$displayPath.display create line	\
			$plotDataB	\
			-tag waveDataB	\
			-fill $display::channelBColor
	}

}

# display::plotStrip
#
# This procedure plots the A and B traces on the strip chart display using the data currently stored in the 
# strip chart data array.
proc display::plotStrip {} {

	#Make sure there is enough data to display
	if {$scope::stripSample < 2} {return}
	
	#Remove the old traces
	set displayPath [display::getDisplayPath]
	$displayPath.graph delete waveDataA
	$displayPath.graph delete waveDataB
	
	#Check to see if we need to autoscale or autoscroll
	display::autoScaleX
	display::autoScrollX
	
	#Update the scroll bar
	display::xScrollService
	
	set plotDataA {}
	set plotDataB {}
	
	#Some pre-calculations to speed things up
	set displayHeight [expr {$display::yAxisEnd-$display::yAxisStart}]
	set boxA [vertical::getBoxSize A]
	set boxB [vertical::getBoxSize B]

	#Determine which samples need to be shown on the screen
	set samplesAvailable [llength $scope::stripData]
	set stripPeriod [timebase::stripSamplePeriodSeconds]
	set first [expr {max(0, round(floor($display::xStart/$stripPeriod)))}]
	if {$first >= $samplesAvailable} {
		return
	}
	set last [expr {round(ceil($display::xEnd/$stripPeriod))}]
	if {$last >= $samplesAvailable} {
		set last $samplesAvailable
	}
	if {$last-$first < 2} {
		return
	}

	#Data sub-sampling for large data sets: about one group of samples per pixel column.  Each
	#group is drawn as its lowest and highest sample, so a single-sample spike is never skipped.
	#(The old step compared the time span in seconds with the width in pixels, and drew only
	#every n-th sample.)
	set dataIncr [expr {max(1, int(($last-$first)/double($display::graphWidth)))}]

	#Process the data that needs to be displayed on the graph
	for {set i $first} {$i < $last} {incr i $dataIncr} {
		set group [lrange $scope::stripData $i [expr {min($i+$dataIncr, $last)-1}]]
		foreach ch {A B} col {2 3} box [list $boxA $boxB] {
			if {[llength $group] == 1} {
				set picks $group
			} else {
				#Lowest and highest sample of the group, in time order
				set sorted [lsort -real -index $col $group]
				set picks [lsort -real -index 1 [list [lindex $sorted 0] [lindex $sorted end]]]
			}
			foreach datum $picks {
				set x [lindex $datum 1]
				if {($x < $display::xStart) || ($x > $display::xEnd)} {continue}
				set y [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*([lindex $datum $col]/(10*$box))}]
				lappend plotData$ch [display::graphPlotX $x] $y
			}
		}
	}

	#A line needs at least 2 points
	if {[llength $plotDataA] < 4} {set plotDataA {}}
	if {[llength $plotDataB] < 4} {set plotDataB {}}

	#Make sure the timebase setting display is up to date
	#timebase::updateIndicator
	
	#Draw the new traces
	if {$vertical::enableA && [llength $plotDataA]} {
		$displayPath.graph create line	\
			$plotDataA	\
			-tag waveDataA	\
			-fill $display::channelAColor
	}
	if {$vertical::enableB && [llength $plotDataB]} {

		$displayPath.graph create line	\
			$plotDataB	\
			-tag waveDataB	\
			-fill $display::channelBColor
	}
	

}

# display::clearDisplay
#
# Deletes the channel A and channel B traces from the oscilloscope display
# and the strip chart display
proc display::clearDisplay {} {

	set displayPath [display::getDisplayPath]
	
	$displayPath.display delete waveDataA
	$displayPath.display delete waveDataB
	
	$displayPath.graph delete waveDataA
	$displayPath.graph delete waveDataB
	
}

# display::graphPlotX
#
# Returns the x-coordinate in screen pixels corresponding to sample number (x)
proc display::graphPlotX {x} {
	variable xAxisStart
	variable xAxisEnd
	variable xStart
	variable xSpan

	return [expr {(($x*1.0-$xStart)/($xSpan))*($xAxisEnd-$xAxisStart)+$xAxisStart}]
}

# display::xAxisLabels
#
# Draws (or redraws) the x-axis labels on the strip chart graph.
proc display::xAxisLabels {} {

	#Get the graph widget path
	set displayPath [display::getDisplayPath]
	
	#Remove the old labels
	$displayPath.graph delete xAxisLabels
	
	#Place the new labels
	for {set i 0} {$i <= 10} {incr i} {
		#Calculate screen location for label
		set x [expr {$display::xAxisStart+($i/10.0)*($display::xAxisEnd-$display::xAxisStart)}]
		#Create label
		set temp [format "%.1f" [expr {$display::xSpan*($i/10.0)+$display::xStart}]]
		if {$temp>1E6} {
			set temp [format "%.1fM" [expr {$temp/1.0E6}]]
		} elseif {$temp > 1E3} {
			set temp [format "%.1fk" [expr {$temp/1.0E3}]]
		}
		#Draw the label
		$displayPath.graph create text	\
			$x [expr {$display::yAxisEnd+10}]	\
			-text $temp	\
			-fill [display::labelColor]	\
			-tag xAxisLabels
	}
}

# display::visibleColor
#
# $color if it shows on the display background, else $fallback if that does, else black or white.
proc display::visibleColor {color fallback} {
	foreach c [list $color $fallback] {
		if {![display::sameAsBackground $c]} {return $c}
	}
	return [display::labelColor]
}

# 1 when the colour can't be told from the display background (R, G and B each within 24 of 255),
# or is not a valid colour
proc display::sameAsBackground {color} {
	if {[catch {winfo rgb . $color} a] || [catch {winfo rgb . $display::backgroundColor} b]} {return 1}
	foreach x $a y $b {
		if {abs($x-$y) > 24*257} {return 0}
	}
	return 1
}

# display::labelColor
#
# Black or white, whichever is readable on the display background colour.
proc display::labelColor {} {
	if {[catch {winfo rgb . $display::backgroundColor} rgb]} {return black}
	lassign $rgb r g b
	#Perceived brightness, 0-65535 per channel
	return [expr {(0.299*$r + 0.587*$g + 0.114*$b) > 32768 ? "black" : "white"}]
}

# display::applyBackground
#
# Sets the background colour of the scope display and the strip chart graph (the strip chart used
# to stay white, with the white cursor readouts unreadable on it).
proc display::applyBackground {color} {
	set display::backgroundColor $color
	set path [display::getDisplayPath]
	$path.display configure -background $color
	$path.graph configure -background $color
	$path.graph itemconfigure xAxisLabels -fill [display::labelColor]
}

# display::xZoom
#
# Zooms the strip chart in or out depending on the input parameter (dir).  The args parameter
# can be used to explicitly set the midpoint of the zoom.
proc display::xZoom {dir args} {
	variable xStart
	variable xEnd
	variable xSpan
	
	#Determine if we are zooming in or out
	if {$dir == "in"} {
		#Disable auto scaling
		if {$display::scrollMode=="autoScale"} {
			set display::scrollMode disabled
		}
		#See if we need to center the zoom on a specified mid-point
		if {$args != ""} {
			set midpoint $args
		} else {
			set midpoint [expr {$xStart+$xSpan/2.0}]
		}
		#Recalculate the span of samples that we are displaying
		set xSpan [expr {floor($xSpan/1.6)}]
		if {$xSpan < 2} {
			set xSpan 2
		}
	} elseif {$dir == "out"} {
		#Disable auto scaling
		if {$display::scrollMode=="autoScale"} {
			set display::scrollMode disabled
		}
		#See if we need to center the zoom on a specified mid-point
		if {$args!=""} {
			set midpoint $args
		} else {
			set midpoint [expr {$xStart+$xSpan/2.0}]
		}
		#Recalculate the span of samples that we are displaying
		set xSpan [expr {floor($xSpan*1.6)}]
	} elseif {$dir=="update"} {
		#Just update the display, don't change the zoom
		set xSpan [expr {$display::xEnd-$display::xStart}]
		set midpoint [expr {$display::xStart+$xSpan/2.0}]
	}
	
	#Hard limit for zooming out
	if {$xSpan>100E6} {
		set xSpan 100E6
	}

	#Calculate the new starting and ending samples based on the midpoit and the new span
	set xStart [expr {$midpoint-$xSpan/2.0}]
	set xEnd [expr {$midpoint+$xSpan/2.0}]
	#Make sure the starting sample is positive
	if {$xStart<0} {
		set xStart 0
		set xEnd [expr {$xStart+$xSpan}]
	}
	#Make sure the end sample does not exceed the hard-limit
	if {$xEnd>100E6} {
		set xEnd 100E6
		set xStart 0
	}
	
	#Update the display
	display::xScrollService
	display::plotStrip

}

# display::xScroll
#
# Scrolls or the strip chart left or right or moves to a specified sample position depending on the input parameter (dir).  
proc display::xScroll {command args} {
	variable xStart
	variable xEnd
	variable xSpan

	#Nothing to scroll through until there are 2 samples (the limit below is the time of the
	#second-to-last sample; with fewer it was empty and the scroll failed with an error)
	if {[llength $scope::stripData] < 2} {return}

	#Determine if we are scrolling or moving
	switch $command {
		"scroll" {
			#Get the scroll distance from the input arguments
			set distance [lindex $args 0]
			#Calculate the new starting sample
			set temp [expr {$xStart+$distance}]
			#Make sure the sample number is positive
			if { $temp < 0} {
				set xStart 0
			} else {
				set xStart $temp
			}
			#Make sure we don't scroll past the available data
			if {$xStart >= [lindex [lindex $scope::stripData end-1] 1]} {
				set xStart [lindex [lindex $scope::stripData end-1] 1]
			}
			#Calculate the new end sample
			set xEnd [expr {$xStart+$xSpan}]
		} "moveto" {
			#Get the new sample position from the input arguments
			set position [lindex $args 0]
			#Calculate the new start and end samples from the moveto position
			#set xStart [expr {round([lindex [lindex $scope::stripData $scope::stripSample] 1]*$position)}]
			set xStart [expr {round([lindex [lindex $scope::stripData end-1] 1]*$position)}]
			set xEnd [expr {$xStart+$xSpan}]
		}
		
	}
	
	#Disable auto scaling
	set display::scrollMode disabled
	
	#Update the display
	display::xScrollService
	display::plotStrip
}

# display::xScrollService
#
# This procedure reconfigures the scroller widget to indicate the displayed position in the data
proc display::xScrollService {} {
	variable xStart
	variable xEnd

	#Update the x-axis labels
	display::xAxisLabels

	set lastSampleTime [lindex [scope::getStripSample [expr {$scope::stripSample-1}]] 1]
	
	#Update the time cursors
	cursor::measureTimeCursors
	
	#Make sure we have samples to display
	if {$scope::stripSample==0} {return}

	#Make sure we have enough samples to fill the screen
	if {($xStart==0)&&($lastSampleTime < $xEnd)} {
		[getDisplayPath].xScroll.scroller set 0.0 1.0
	} else {
		#Determine how much of the data is being displayed
		set start [expr {$xStart*1.0/$lastSampleTime}]
		set end [expr {$xEnd*1.0/$lastSampleTime}]
		
		#Adjust the scroll bar
		[getDisplayPath].xScroll.scroller set $start $end
	}

	display::updateMarker 0
}

# display::autoScaleX
#
# This procedure automatically scales the x-axis to display all of the available data
proc display::autoScaleX {} {
	variable xStart
	variable xEnd
	variable xSpan

	if {$display::scrollMode=="autoScale"} {
		set xStart 0
		
		#Get the index of the last sample
		set max [lindex [scope::getStripSample [expr {$scope::stripSample-1}]] 1]
		if {$max<10} {
			set xEnd 10
		} else {
			set xEnd $max
		}
		
		#Set the span to the full range
		set xSpan [expr {$xEnd-$xStart}]
		
		#Update the scroll bar
		xScrollService
	}
}

# display::autoScrollX
#
# This procedure automatically scrolls so that the newest samples are always visible.  The scrolling
# is performed while maintaining the zoom level of the x-axis.
proc display::autoScrollX {} {
	variable xStart
	variable xEnd
	variable xSpan
	
	
	if {$display::scrollMode=="autoScroll"} {
		
		#Determine the last (newest) sample
		set lastSampleTime [lindex [scope::getStripSample [expr {$scope::stripSample-1}]] 1]
		if {$lastSampleTime < 10} {
			set xEnd 10
		} else {
			set xEnd $lastSampleTime
		}
		
		#Adjust the starting point so that the newest sample is the last sample displayed
		set xStart [expr {$xEnd-$xSpan}]
		if {$xStart < 0} {
			set xStart 0
		}

		#Update the scroll bar
		xScrollService
	}
}

# display::createGridPopup
#
# Creates a pop-up menu for adjusting the scope grid display
proc display::createGridPopup {displayPath mode} {

	#Create a sub-menu for grid options
	menu $displayPath.popup.gridMenu -tearoff 0
	
	#Strip chart controls
	if {$mode=="strip"} {
	
		#Scaling/Scrolling Controls
		$displayPath.popup add separator
		$displayPath.popup add checkbutton	\
			-label "Auto Scroll"	\
			-variable display::autoScrollEnable	\
			-command {
				set display::autoScaleEnable 0
				display::updateScrollMode
			}
		$displayPath.popup add checkbutton	\
			-label "Auto Scale"	\
			-variable display::autoScaleEnable	\
			-command {
				set display::autoScrollEnable 0
				display::updateScrollMode
			}
		$displayPath.popup add command	\
			-label "Set X-Axis Max/Min"	\
			-command {display::showGraphSettings; focus .graphSettings.x}
	}
	
	#Grid-related controls
	$displayPath.popup add separator
	$displayPath.popup add cascade	\
		-menu $displayPath.popup.gridMenu	\
		-label "Grid"
	$displayPath.popup.gridMenu add check	\
		-label "X-Axis Grid"	\
		-variable display::xGridEnabled	\
		-command display::drawAxes
	$displayPath.popup.gridMenu add check	\
		-label "Y-Axis Grid"		\
		-variable display::yGridEnabled	\
		-command display::drawAxes
	$displayPath.popup.gridMenu add separator
	$displayPath.popup.gridMenu add command	\
		-label "Color Options"	\
		-command display::showColorOptions
	#$displayPath.popup.gridMenu add command	\
	#	-label "X-Axis Color..."	\
	#	-command {
	#		set newColor [tk_chooseColor]
	#		if {$newColor != ""} {
	#			set display::xGridColor $newColor
	#			display::drawAxes
	#		}
	#	}
	#$displayPath.popup.gridMenu add command	\
	#	-label "Y-Axis Color..."	\
	#	-command {
	#		set newColor [tk_chooseColor]
	#		if {$newColor != ""} {
	#			set display::yGridColor $newColor
	#			display::drawAxes
	#		}
	#	}
}

# display::updateScrollMode
#
# Updates the display::scrollMode variable whenever the user changes scrolling modes
proc display::updateScrollMode {} {

	if {$display::autoScaleEnable} {
		set display::scrollMode autoScale
	} elseif {$display::autoScrollEnable} {
		set display::scrollMode autoScroll
	} else {
		set display::scrollMode disabled
	}

}

# display::showGraphSettings
#
# Creates a window which holds controls for adjusting the strip chart display settings.
proc display::showGraphSettings {} {

	if {![winfo exists .graphSettings]} {
		
		toplevel .graphSettings
		wm title .graphSettings "Strip Chart Graph Settings"
		
		#Frame to hold x-axis settings
		frame .graphSettings.x	\
			-relief groove	\
			-borderwidth 2
			
		#X-Axis Limit Settings
		frame .graphSettings.x.limits	\
			-relief groove	\
			-borderwidth 1
		label .graphSettings.x.limits.title	\
			-text "X Axis Limits"	\
			-font {-weight bold -size -12}
		label .graphSettings.x.limits.startTitle	\
			-text "Start:"
		entry .graphSettings.x.limits.start	\
			-validate focusout	\
			-validatecommand {display::checkGraphLimit x start}	\
			-width 10	\
			-justify center
		bind .graphSettings.x.limits.start <KeyPress-Return> {set display::scrollMode disabled;.graphSettings.x.limits.start validate}
		.graphSettings.x.limits.start insert 0 $display::xStart
		label .graphSettings.x.limits.endTitle	\
			-text "End:"
		entry .graphSettings.x.limits.end	\
			-validate focusout	\
			-validatecommand {display::checkGraphLimit x end}	\
			-width 10	\
			-justify center
		bind .graphSettings.x.limits.end <KeyPress-Return> {set display::scrollMode disabled;.graphSettings.x.limits.end validate}
		.graphSettings.x.limits.end insert 0 $display::xEnd
		checkbutton .graphSettings.x.limits.autoscale	\
			-text "Auto Scale"	\
			-variable display::autoScaleEnable	\
			-command {
				set display::autoScrollEnable 0
				display::updateScrollMode
			}
		checkbutton .graphSettings.x.limits.autoscroll	\
			-text "Auto Scroll"	\
			-variable display::autoScrollEnable	\
			-command {
				set display::autoScaleEnable 0
				display::updateScrollMode
			}
		grid .graphSettings.x.limits.title -row 0 -column 0 -columnspan 2
		grid .graphSettings.x.limits.startTitle -row 1 -column 0
		grid .graphSettings.x.limits.start -row 1 -column 1
		grid .graphSettings.x.limits.endTitle -row 2 -column 0
		grid .graphSettings.x.limits.end -row 2 -column 1
		grid .graphSettings.x.limits.autoscale -row 3 -column 0 -columnspan 2
		grid .graphSettings.x.limits.autoscroll -row 4 -column 0 -columnspan 2
		
		#Place x-axis settings frames
		grid .graphSettings.x.limits -row 0 -column 0
		
		#Close button
		button .graphSettings.close	\
			-text "Close"	\
			-command {destroy .graphSettings}
		
		#Place main settings frames
		grid .graphSettings.x -row 0 -column 0
		grid .graphSettings.close -row 1 -column 0 -sticky we
		
	} else {
		#Window already exists, bring it up
		wm deiconify .graphSettings
		raise .graphSettings
		focus .graphSettings
	}

}

# display::checkGraphLimit
#
# This is a helper procedure which checks values entered by the user against
# limits for the software/hardware
proc display::checkGraphLimit {axis pos} {

	if {$axis=="x"} {
		if {$pos=="end"} {
			#Get the value from the entry widget
			set newValue [.graphSettings.x.limits.end get]
			#Make sure the value is an integer
			if {[string is integer -strict $newValue]!=1} {
				tk_messageBox	\
					-default ok	\
					-icon error	\
					-message "Value must be an integer."	\
					-parent .graphSettings	\
					-title "Value Error"	\
					-type ok
				return 0
			}
			if {$newValue<=$display::xStart} {
				tk_messageBox	\
					-default ok	\
					-icon error	\
					-message "X Axis end value must be greater than the start value."	\
					-parent .graphSettings	\
					-title "Value Error"	\
					-type ok
				return 0
			}
			if {$newValue>100E6} {
				tk_messageBox	\
					-default ok	\
					-icon error	\
					-message "X Axis value is too large."	\
					-parent .graphSettings	\
					-title "Value Error"	\
					-type ok
				return 0
			}
			set display::xEnd $newValue
			display::xZoom update
			return 1
		} elseif {$pos=="start"} {
			#Get the value from the entry widget
			set newValue [.graphSettings.x.limits.start get]
			#Make sure the value is an integer
			if {[string is integer -strict $newValue]!=1} {
				tk_messageBox	\
					-default ok	\
					-icon error	\
					-message "Value must be an integer."	\
					-parent .graphSettings	\
					-title "Value Error"	\
					-type ok
				return 0
			}
			if {$newValue<0} {
				tk_messageBox	\
					-default ok	\
					-icon error	\
					-message "X Axis start value must be positive."	\
					-parent .graphSettings	\
					-title "Value Error"	\
					-type ok
				return 0
			}
			if {$newValue>=$display::xEnd} {
				tk_messageBox	\
					-default ok	\
					-icon error	\
					-message "X Axis start value must be smaller than the end value."	\
					-parent .graphSettings	\
					-title "Value Error"	\
					-type ok
				return 0
			}
			set display::xStart $newValue
			display::xZoom update
			return 1
		} else {
			return 0
		}
	} else {
		return 0
	}

}

# display::updateMarker
#
# This procedure updates the data marker in strip chart mode.  The boolean "snap" parameter
# determines if this routine snaps the displayed data to the marker.
proc display::updateMarker {snap} {

	#Remove the old marker
	set displayPath "[display::getDisplayPath].graph"
	$displayPath delete dataMarker

	#Make sure a marker is defined
	if {$recorder::sampleMarker==""} {return}
	
	#Make sure the marker is within our data set
	#(samples are numbered 0 .. stripSample-1; after a reset there are none and the marker
	#used to read an empty sample and fail)
	if {($recorder::sampleMarker<0)||($recorder::sampleMarker>=$scope::stripSample)} {return}
	
	#X-Position of the sample
	set xT [lindex [scope::getStripSample $recorder::sampleMarker] 1]
	
	#Turn off auto-scrolling if we are snapping
	if {$snap} {
		set display::scrollMode disabled
	}
	
	#See if we need to snap the display to the marker position
	if {$snap} {
		if {($xT > $display::xEnd)||($xT < $display::xStart)} {
			set xSpan [expr {$display::xEnd-$display::xStart}]
			set display::xStart [expr {$xT-$xSpan/2.0}]
			set display::xEnd [expr {$display::xStart+$xSpan}]
			display::plotStrip
		}
	}
	
	#X screen coordinate of the sample
	set x [display::graphPlotX $xT]
	
	#Y-Coordinate of the sample
	set displayHeight [expr {$display::yAxisEnd-$display::yAxisStart}]
	set datum [scope::getStripSample $recorder::sampleMarker]
	set yA [lindex $datum 2]
	set yB [lindex $datum 3]
	#Same as the trace (display::plotStrip): screen voltage, positive is up, probe included in the box size
	#(it used "+", so the marker sat mirrored about the centre, and ignored the probe setting)
	set yA [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($yA/(10*[vertical::getBoxSize A]))}]
	set yB [expr {$displayHeight/2.0+$display::yAxisStart-$displayHeight*($yB/(10*[vertical::getBoxSize B]))}]
	
	#Draw the marker for channel A
	$displayPath create line	\
		$x [expr {$yA-2}]	\
		$x [expr {$yA-22}]	\
		-tag dataMarker		\
		-fill $display::channelAColor	\
		-width 2
	$displayPath create polygon	\
		$x [expr {$yA-2}]	\
		[expr {$x+3}] [expr {$yA-8}]	\
		[expr {$x-3}] [expr {$yA-8}]	\
		-tag dataMarker	\
		-fill $display::channelAColor	\
		-width 2
	$displayPath create oval	\
		[expr {$x-2}] [expr {$yA-2}]	\
		[expr {$x+3}] [expr {$yA+3}]	\
		-fill $display::channelAColor	\
		-outline $display::channelAColor	\
		-tag dataMarker
	
	#Draw the marker for channel B
	$displayPath create line	\
		$x [expr {$yB-2}]	\
		$x [expr {$yB-22}]	\
		-tag dataMarker		\
		-fill $display::channelBColor	\
		-width 2
	$displayPath create polygon	\
		$x [expr {$yB-2}]	\
		[expr {$x+3}] [expr {$yB-8}]	\
		[expr {$x-3}] [expr {$yB-8}]	\
		-tag dataMarker	\
		-fill $display::channelBColor	\
		-width 2
	$displayPath create oval	\
		[expr {$x-2}] [expr {$yB-2}]	\
		[expr {$x+3}] [expr {$yB+3}]	\
		-fill $display::channelBColor	\
		-outline $display::channelBColor	\
		-tag dataMarker
}

# display::toggleXYMode
#
# This procedure is called when the user changes into or out of XY display mode,
# It cleans up the display if XY is disabled.
proc display::toggleXYMode {} {

	if {!$display::xyEnable} {
		set displayPath [display::getDisplayPath]
		$displayPath.display delete xyLabel
		$displayPath.display delete xyPlotTag
	}
}

# display::plotXY
#
# This procedure creates the X-Y plot on the scope display using the data in the scope::scopeData array.
proc display::plotXY {} {

	#Make sure XY mode is enabled
	if {!$display::xyEnable} {return}
	
	#Get the widget path for the scope display
	set displayPath [display::getDisplayPath]
	$displayPath.display delete xyPlotTag
	
	#Get the current scope data
	set dataA [lindex $scope::scopeData 0]
	set dataB [lindex $scope::scopeData 1]
	
	#One scale for both axes: the plot area is 4:3 with 10 x 10 divisions, so a division is wider
	#than high, and using each axis's own division would draw a circle (equal V/div) as an ellipse
	#1.33 times wider than high.  X uses the vertical division size, centred, so channel A at
	#+-5 divisions reaches 3/4 of the width.
	set pxPerDiv [expr {($display::yAxisEnd-$display::yAxisStart)/10.0}]
	set xc [expr {($display::xAxisStart+$display::xAxisEnd)/2.0}]
	set yc [expr {($display::yAxisStart+$display::yAxisEnd)/2.0}]

	#X-Data created from channel A
	set xData {}
	set boxA [vertical::getBoxSize A]
	foreach actualVoltage [vertical::screenVoltages $dataA A] {
		lappend xData [expr {$xc+$pxPerDiv*$actualVoltage/$boxA}]
	}

	#Y-Data created from channel B
	set yData {}
	set boxB [vertical::getBoxSize B]
	foreach actualVoltage [vertical::screenVoltages $dataB B] {
		lappend yData [expr {$yc-$pxPerDiv*$actualVoltage/$boxB}]
	}
	
	#Build the X-Y trace data array
	set plotData {}
	foreach xDatum $xData yDatum $yData {
		lappend plotData $xDatum $yDatum
	}
	
	#Draw the X-Y trace
	$displayPath.display create line	\
		$plotData		\
		-tag xyPlotTag	\
		-fill "green"

}

proc display::showColorOptions {} {
	#Check to see if the color preferences dialog is already open
	if {[winfo exists .color]} {
		raise .color
		focus .color
		return
	}
	
	#Create the color preferences window
	toplevel .color
	wm resizable .color 0 0
	wm title .color "Color Preferences"
	
	labelframe .color.colors	\
		-text "Oscilloscope Display"	\
		-borderwidth 2		\
		-padx 10	\
		-pady 10
	
	label .color.colors.colorLabel -text "Color"
	
	#Scope Display Background
	label .color.colors.backgroundLabel -text "Scope Background"
	button .color.colors.backgroundButton	\
		-background $display::backgroundColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				display::applyBackground $newColor
				#The centre lines' colour depends on the background (display::visibleColor)
				display::drawAxes
				.color.colors.backgroundButton configure -background $newColor
			}
		}
		
	#Scope X Grid
	label .color.colors.xGridLabel -text "Scope X Grid"
	button .color.colors.xGridButton	\
		-background $display::xGridColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				set display::xGridColor $newColor
				display::drawAxes
				.color.colors.xGridButton configure -background $newColor
			}
		}
		
	#Scope Y Grid
	label .color.colors.yGridLabel -text "Scope Y Grid"
	button .color.colors.yGridButton	\
		-background $display::yGridColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				set display::yGridColor $newColor
				display::drawAxes
				.color.colors.yGridButton configure -background $newColor
			}
		}
	
	#Scope Border
	label .color.colors.borderLabel -text "Border, Centre Lines"
	button .color.colors.borderButton	\
		-background $display::axisColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				set display::axisColor $newColor
				display::drawAxes
				.color.colors.borderButton configure -background $newColor
			}
		}
		
	grid .color.colors.colorLabel -row 0 -column 1
	
	grid .color.colors.backgroundLabel -row 1 -column 0
	grid .color.colors.backgroundButton -row 1 -column 1
	grid .color.colors.xGridLabel -row 2 -column 0
	grid .color.colors.xGridButton -row 2 -column 1
	grid .color.colors.yGridLabel -row 3 -column 0
	grid .color.colors.yGridButton -row 3 -column 1
	grid .color.colors.borderLabel -row 4 -column 0
	grid .color.colors.borderButton -row 4 -column 1
	
	#Oscilloscope Trace Colors
	labelframe .color.traces	\
		-text "Oscilloscope Traces"	\
		-borderwidth 2		\
		-padx 10	\
		-pady 10
		
	label .color.traces.colorLabel -text "Color"
	
	#Channel A
	label .color.traces.aLabel -text "Channel A"
	button .color.traces.aButton	\
		-background $display::channelAColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				set display::channelAColor $newColor
				.color.traces.aButton configure -background $newColor
				cursor::reDrawChAGndCursor
				cursor::toggleChACursor; cursor::toggleChACursor
			}
		}
		
	#Channel B
	label .color.traces.bLabel -text "Channel B"
	button .color.traces.bButton	\
		-background $display::channelBColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				set display::channelBColor $newColor
				.color.traces.bButton configure -background $newColor
				cursor::reDrawChBGndCursor
				cursor::toggleChBCursor; cursor::toggleChBCursor
			}
		}
	
	grid .color.traces.colorLabel -row 0 -column 1
	
	grid .color.traces.aLabel -row 1 -column 0 -padx 14
	grid .color.traces.aButton -row 1 -column 1 -padx 15
	grid .color.traces.bLabel -row 2 -column 0
	grid .color.traces.bButton -row 2 -column 1

	#Cursor Colors
	labelframe .color.cursors	\
		-text "Cursors"	\
		-borderwidth 2		\
		-padx 10	\
		-pady 10
		
	label .color.cursors.colorLabel -text "Color"
	
	#Trigger Cursor
	label .color.cursors.trigLabel -text "Trigger Cursor"
	button .color.cursors.trigButton	\
		-background $cursor::trigColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				set cursor::trigColor $newColor
				.color.cursors.trigButton configure -background $newColor
				cursor::reDrawTriggerCursor
			}
		}
		
	#Trigger Point Cursor
	label .color.cursors.timeLabel -text "Trigger Point Cursor"
	button .color.cursors.timeButton	\
		-background $cursor::timeColor	\
		-width 2	\
		-height 1	\
		-command {
			set newColor [tk_chooseColor]
			if {$newColor != ""} {
				set cursor::timeColor $newColor
				.color.cursors.timeButton configure -background $newColor
				cursor::reDrawXCursor
			}
		}
	
	grid .color.cursors.colorLabel -row 0 -column 1
	
	grid .color.cursors.trigLabel -row 1 -column 0
	grid .color.cursors.trigButton -row 1 -column 1
	grid .color.cursors.timeLabel -row 2 -column 0
	grid .color.cursors.timeButton -row 2 -column 1
	
	button .color.resetDefaults	\
		-text "Reset to Defaults"	\
		-command display::resetColorDefaults
	
	button .color.saveExit	\
		-text "Save and Close"	\
		-command {
			display::saveDisplaySettings
			destroy .color
		}
		
	grid .color.colors -row 0 -column 0 -sticky we
	grid .color.traces -row 1 -column 0 -sticky we
	grid .color.cursors -row 2 -column 0 -sticky we
	grid .color.resetDefaults -row 3 -column 0 -pady 5
	grid .color.saveExit -row 4 -column 0 -pady 5
	
}

proc display::saveDisplaySettings {} {

	set fileId [open color.cfg w]
	puts $fileId $display::backgroundColor
	puts $fileId $display::xGridColor
	puts $fileId $display::yGridColor
	puts $fileId $display::axisColor
	puts $fileId $display::channelAColor
	puts $fileId $display::channelBColor
	puts $fileId $cursor::trigColor
	puts $fileId $cursor::timeColor
	close $fileId

}

proc display::readColorSettings {} {

	#See if there are any saved preferences
	if [catch {open color.cfg r} fileId] {
		puts "No custom color preferences found."
	} else {
		#Background, X grid, Y grid, border, trace A, trace B, trigger cursor, trigger point cursor
		set colorVars {display::backgroundColor display::xGridColor display::yGridColor display::axisColor	\
			display::channelAColor display::channelBColor cursor::trigColor cursor::timeColor}
		foreach colorVar $colorVars {
			if {[gets $fileId line] < 0} {break}
			#Skip blank or invalid entries and keep the default, a bad color would abort startup
			set line [string trim $line]
			if {($line == "") || [catch {winfo rgb . $line}]} {
				puts "Ignoring invalid color \"$line\" for $colorVar in color.cfg"
				continue
			}
			set $colorVar $line
		}
		close $fileId
		display::applyBackground $display::backgroundColor
		display::drawAxes
		puts "Custom color preferences found."
	}

}

proc display::resetColorDefaults {} {
	
	#The analog CRT look (see the Grid Parameters at the top)
	display::applyBackground "#06140f"
	.color.colors.backgroundButton configure -background "#06140f"

	set display::xGridColor "#1b5640"
	display::drawAxes
	.color.colors.xGridButton configure -background "#1b5640"

	set display::yGridColor "#1b5640"
	display::drawAxes
	.color.colors.yGridButton configure -background "#1b5640"

	set display::axisColor "#2c7a57"
	display::drawAxes
	.color.colors.borderButton configure -background "#2c7a57"

	set display::channelAColor yellow
	.color.traces.aButton configure -background yellow
	cursor::reDrawChAGndCursor
	cursor::toggleChACursor; cursor::toggleChACursor

	set display::channelBColor cyan
	.color.traces.bButton configure -background cyan
	cursor::reDrawChBGndCursor
	cursor::toggleChBCursor; cursor::toggleChBCursor
	
	set cursor::trigColor green
	.color.cursors.trigButton configure -background green
	cursor::reDrawTriggerCursor
	
	set cursor::timeColor violet
	.color.cursors.timeButton configure -background violet
	cursor::reDrawXCursor

}
