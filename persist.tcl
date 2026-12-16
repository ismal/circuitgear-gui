#File: calibration.tcl
#Syscomp USB Oscilloscope GUI
#Scope Display Persistence Package

#JG
#Copyright 2008 Syscomp Electronic Design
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


package provide persist 1.0

namespace eval persist {

	variable chA [list]
	variable chB [list]
	variable levelsOfPersistence Off

	#Infinite persistence is painted into this image: one canvas item however long it runs,
	#instead of one more line per channel for every capture
	variable image ""
	#Background colour the image was filled with
	variable imageBackground ""
	#Which pixels already show each channel's colour: one string of 0/1 per pixel column, so only
	#new pixels are put into the image (painting is slow, and a steady trace soon adds nothing new).
	#Kept per channel: where A paints over B, B's record is cleared so B is painted on top again
	variable paintedA
	array set paintedA {}
	variable paintedB
	array set paintedB {}

}

proc persist::updatePersist {plotDataA plotDataB} {

	if {$persist::levelsOfPersistence == "Off"} {
		set scopePath [display::getDisplayPath]
		$scopePath.display delete persistA
		$scopePath.display delete persistB
		persist::clearImage
		return
	}

	if {$persist::levelsOfPersistence == "infinite"} {
		set image [persist::infiniteImage]
		if {$vertical::enableA} {persist::paintTrace $image $plotDataA $display::channelAColor A}
		if {$vertical::enableB} {persist::paintTrace $image $plotDataB $display::channelBColor B}
		return
	}

	if { [llength $persist::chA] >= $persist::levelsOfPersistence } {
		set persist::chA [lreplace $persist::chA 0 0]
	}
	set persist::chA [linsert $persist::chA end $plotDataA]
	
	if { [llength $persist::chB] >= $persist::levelsOfPersistence } {
		set persist::chB [lreplace $persist::chB 0 0]
	}
	set persist::chB [linsert $persist::chB end $plotDataB]
	
	persist::plotPersist
}

# persist::fadeColor
#
# The colour of the persisted trace number $age (0 = oldest) of $count: the channel colour mixed
# with the background, the oldest closest to the background.  (It used to go from white to red for
# A and from white-cyan to blue for B, which only looked right on a white background with red/blue
# traces: on a dark screen the oldest trace was the brightest.)
proc persist::fadeColor {color age count} {
	if {[catch {winfo rgb . $color} fg] || [catch {winfo rgb . $display::backgroundColor} bg]} {
		return $color
	}
	set w [expr {($age+1.0)/($count+1.0)}]
	set hex "#"
	foreach f $fg b $bg {
		append hex [format %02x [expr {round(($w*$f + (1.0-$w)*$b)/257.0)}]]
	}
	return $hex
}

# persist::plotPersist
#
# Draws the last 4, 8 or 16 traces, fading out
proc persist::plotPersist {} {

	set scopePath [display::getDisplayPath]

	$scopePath.display delete persistA
	$scopePath.display delete persistB

	foreach ch {A B} enable [list $vertical::enableA $vertical::enableB]	\
			traces [list $persist::chA $persist::chB]	\
			color [list $display::channelAColor $display::channelBColor] {
		if {!$enable} continue
		set count [llength $traces]
		set age 0
		foreach oldWaveform $traces {
			$scopePath.display create line	\
				$oldWaveform	\
				-tag persist$ch	\
				-fill [persist::fadeColor $color $age $count]
			incr age
		}
	}

}

# persist::infiniteImage
#
# The image infinite persistence paints into, covering the whole scope display.  A new or resized
# display gets a new, empty image (old traces were drawn at a different scale).
proc persist::infiniteImage {} {
	variable image
	variable imageBackground

	set canvas "[display::getDisplayPath].display"
	set width [$canvas cget -width]
	set height [$canvas cget -height]
	if {($image eq "") || ([image width $image] != $width) || ([image height $image] != $height)
			|| ($imageBackground ne $display::backgroundColor)} {
		persist::clearImage
		set image [image create photo -width $width -height $height]
		#An opaque image keeps painting fast (Tk tracks the set pixels of a transparent one
		#piece by piece); it is the lowest canvas item, so the grid is drawn over it
		$image put [list [list $display::backgroundColor]] -to 0 0 $width $height
		set imageBackground $display::backgroundColor
	}
	#Clearing the display may have removed the canvas item; the image itself is kept
	if {![llength [$canvas find withtag persistImage]]} {
		$canvas create image 0 0 -anchor nw -image $image -tag persistImage
		$canvas lower persistImage
	}
	return $image
}

# persist::paintTrace
#
# Paints a trace (x y x y ... in canvas coordinates) into the persistence image.  Each pixel
# column gets the vertical span the line covers there; columns without new pixels are skipped.
# channel is A or B.  B is painted after A and stays on top: A's pixels clear B's record there.
proc persist::paintTrace {image plot color channel} {
	upvar #0 ::persist::painted$channel painted

	set width [image width $image]
	set height [image height $image]

	#Vertical span of the trace in each pixel column
	array set top {}
	array set bottom {}
	set prevX ""
	set prevY ""
	foreach {x y} $plot {
		if {$prevX ne ""} {
			set c0 [expr {int(round($prevX))}]
			set c1 [expr {int(round($x))}]
			if {$c1 <= $c0} {set c1 [expr {$c0+1}]}
			for {set c $c0} {$c < $c1} {incr c} {
				set ya [expr {$prevY + ($y-$prevY)*double($c-$c0)/($c1-$c0)}]
				set yb [expr {$prevY + ($y-$prevY)*double($c+1-$c0)/($c1-$c0)}]
				set t [expr {int(floor(min($ya,$yb)))}]
				set b [expr {int(ceil(max($ya,$yb)))}]
				if {![info exists top($c)] || ($t < $top($c))} {set top($c) $t}
				if {![info exists bottom($c)] || ($b > $bottom($c))} {set bottom($c) $b}
			}
		}
		set prevX $x
		set prevY $y
	}

	#Paint only the columns that have pixels which are not painted yet
	foreach c [array names top] {
		if {($c < 0) || ($c >= $width)} {continue}
		set t [expr {max(0, $top($c))}]
		set b [expr {min($height-1, $bottom($c))}]
		if {$b < $t} {continue}
		if {![info exists painted($c)]} {set painted($c) [string repeat 0 $height]}
		if {[string first 0 [string range $painted($c) $t $b]] < 0} {continue}
		$image put [list [list $color]] -to $c $t [expr {$c+1}] [expr {$b+1}]
		set painted($c) [string replace $painted($c) $t $b [string repeat 1 [expr {$b-$t+1}]]]
		if {($channel eq "A") && [info exists ::persist::paintedB($c)]} {
			set ::persist::paintedB($c) [string replace $::persist::paintedB($c) $t $b [string repeat 0 [expr {$b-$t+1}]]]
		}
	}
}

# persist::clearImage
#
# Removes the infinite persistence picture
proc persist::clearImage {} {
	variable image
	variable paintedA
	variable paintedB
	array unset paintedA
	array unset paintedB
	if {$image eq ""} {return}
	catch {[display::getDisplayPath].display delete persistImage}
	image delete $image
	set image ""
}

proc persist::changeLevels {} {

	set scopePath [display::getDisplayPath]
	$scopePath.display delete persistA
	$scopePath.display delete persistB
	persist::clearImage
	set persist::chA {}
	set persist::chB {}

}

.menubar.scopeView.viewMenu add separator

menu .menubar.scopeView.persist -tearoff 0
.menubar.scopeView.persist add radiobutton	\
	-label "Off"	\
	-variable persist::levelsOfPersistence	\
	-value "Off"	\
	-command persist::changeLevels
.menubar.scopeView.persist add radiobutton	\
	-label "4"	\
	-variable persist::levelsOfPersistence	\
	-value "4"	\
	-command persist::changeLevels
.menubar.scopeView.persist add radiobutton	\
	-label "8"	\
	-variable persist::levelsOfPersistence	\
	-value "8"	\
	-command persist::changeLevels
.menubar.scopeView.persist add radiobutton	\
	-label "16"	\
	-variable persist::levelsOfPersistence	\
	-value "16"	\
	-command persist::changeLevels
.menubar.scopeView.persist add radiobutton	\
	-label "Infinite"	\
	-variable persist::levelsOfPersistence	\
	-value "infinite"	\
	-command persist::changeLevels

.menubar.scopeView.viewMenu add cascade	\
	-menu .menubar.scopeView.persist		\
	-label "Digital Persistence"
