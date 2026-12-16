#File: netalyzer.tcl
#Syscomp Electronic Design
#Network Analysis Toolbox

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

namespace eval net {

#Frequency Parameters
#set startFrequency 10
set startFrequency 100
#set endFrequency 200000
set endFrequency 200E3
#Highest end frequency on a CGM-101 (the SIG-101 stays at 200 kHz).  The sweep samples at 1 MS/s
#above 5 kHz, so the limit stays below 500 kHz (half the sample rate).
set miniMaxFrequency 450E3
#CGM-101: channel B's signal reaches the A/D converter later than channel A's, by an amount that
#depends on the range of each channel (the low range, P a / P b, adds about 128 ns on A and 96 ns on B).
#It is a fixed time delay: the same at every sample rate and signal amplitude, AC or DC coupled, within
#a few ns from 100 to 450 kHz.  Uncorrected it adds -360*f*delay to the phase: -5 deg at 200 kHz
#(low/low), and at 450 kHz -16 deg (high/high) or -31 deg (A high, B low).
#Key: range of A then of B, H = high (P A, P B, vertical index above 4), L = low (P a, P b).  In seconds,
#for triggered captures (trigger byte 2, as the analyzer takes them); in forced ones (byte 3, no trigger)
#the delay is about 5 ns shorter.  Measured on one unit; another one may differ by some ns.
set miniChannelDelay {HH 97E-9 LL 65E-9 HL 193E-9 LH -31E-9}
set miniForcedDelayChange -5E-9
#Add 360*f*delay to each measured phase (phase plot popup menu; net::channelDelay)
set correctChannelDelay 1
#set startValuePow -1
set startValuePow [expr {log10($startFrequency)}]
set endValuePow [expr {log10($endFrequency)}]
set frequencyLogStep 1.1
set frequencyLinStep 100
#What the step slider and the typed step (net::setFrequencyStep) allow; settings files and bode.cfg
#are checked against the same ranges (the slider used to change a value outside them silently)
set logStepRange {1.01 1.25}
set linStepRange {0.1 100000}
set frequencyStepMode "log"
#Step option shown in the GUI: "log" (multiply by frequencyLogStep), "decade" (frequencyDecadePoints
#points spaced evenly in Hz inside each decade, still on the log axis) or "linear".
#frequencyStepMode stays "log" for both log options because it also selects the axis type.
set stepChoice "log"
set frequencyDecadePoints 18

#Device Status
set currentFrequency 1
set currentFrequencyDisplay 1
set chAScale "25V Max"
set chBScale "25V Max"
set status "Idle"
set analyzeEnable 0
#Mode currently built by toggleOpMode (main.tcl starts in "CircuitGear")
set activeMode "CircuitGear"
#Set while the capture requested by analyzeFrequency has not been processed yet
set capturePending 0
#Set while startSweep waits for the stopped sweep's last capture
set sweepStarting 0
#Incremented by every net::analyze, see net::sweepIsCurrent
set sweepGeneration 0
#Set when scope::processData ignored an older capture while this point's capture was pending
set ignoredCapture 0
#Largest number of points a linear sweep may have (see net::analyze)
set maxSweepPoints 5000

# net::showStartState
#
# Keeps the START button pressed in (light green) while a sweep runs.  Called whenever
# analyzeEnable changes, so it also releases when the sweep finishes or stops on an error.
#Absolute name: this is inside "namespace eval net", where net::showStartState would mean ::net::net::...
proc ::net::showStartState {args} {
	set startButton .net.controls.inputs.buttons.start
	if {![winfo exists $startButton]} {return}
	if {$net::analyzeEnable} {
		$startButton configure -relief sunken -background "light green" -activebackground "light green"
	} else {
		$startButton configure -relief raised	\
			-background [lindex [$startButton configure -background] 3]	\
			-activebackground [lindex [$startButton configure -activebackground] 3]
		#One place for STOP, normal completion and every error path
		set net::status "Idle"
	}
	#The frequency list is built when the sweep starts, so range and step can't change
	#until it ends; update_xValues would otherwise rebuild the plot positions mid-sweep
	set state [expr {$net::analyzeEnable ? "disabled" : "normal"}]
	foreach w {startValue startFrequency endValue endFrequency stepValue frequencyStep
			stepMode.log stepMode.decade stepMode.linear} {
		.net.controls.inputs.$w configure -state $state
	}
}
trace add variable ::net::analyzeEnable write ::net::showStartState

# additionl debug fields
set debugField2 " "
set debugField2 " "

#Graph Geometry
set plotWidth  900
set plotHeight 300
set minimumGraphWidth  $plotWidth
set minimumGraphHeight $plotHeight
set topBorder    15
set bottomBorder 15
set leftBorder   35
set rightBorder  30

#Scope Display Geometry
set scopePlotWidth  256
set scopePlotHeight 200

set sineRef {}
set cosRef  {}

set testFrequencies {}
set testFrequencyIndex 0
set xValues {}

set captureOK 0
set numIterations 0
set netTimeout 0

set xFreq {}
set yMag {}
set yPhase {}
set quality {}

# IS mod, this simple ref array is not used anymore as a main one but as a temporary buffer for dealing with other 0 1 2 and 3 arrays from below
# main reference array
set refFreq {}
set refMag {}
set refPhase {}
set refQuality {}
set referenceEnabled 0
set referenceColor "light grey"

# 4 more reference-cells 
set refFreq0 {}
set refMag0 {}
set refPhase0 {}
set refQuality0 {}
set referenceEnabled0 0
set referenceColor0 "orange red"

set refFreq1 {}
set refMag1 {}
set refPhase1 {}
set refQuality1 {}
set referenceEnabled1 0
set referenceColor1 "deep sky blue"

set refFreq2 {}
set refMag2 {}
set refPhase2 {}
set refQuality2 {}
set referenceEnabled2 0
set referenceColor2 "gold"

set refFreq3 {}
set refMag3 {}
set refPhase3 {}
set refQuality3 {}
set referenceEnabled3 0
set referenceColor3 "magenta"

#Constants
set pi [expr {atan(1) * 4}]

set topTick 0
set botTick 0

set maxAmplitude 0

set scientificNotation 1

set phaseOffset 90

set resonantEnable 0

set gripperImage [image create photo -file "$::images/Gripper.gif"]

set buildOutResistorValues {"50\u2126" "5k\u2126" "500k\u2126"}
set buildOutResistorUnicode [lindex $buildOutResistorValues 0]
set buildOutResitorValue 50

set debugEnable 0

#Print the per-point measurement details to the console during a sweep (net::dbg).  Off: about
#20 lines per point slowed the sweep down 2-3x with the console window (a Tk text widget)
set verbose 0

#Set by the first point of a sweep (net::analyze resets them)
set sweepRateSet 0
set sweepCouplingSet 0

# IS additions, until the end
# colors for minor and major grid lines
set myTicksMajorColor "honeydew4"
set myTicksMinorColor "antiquewhite4"

# max and min limits for Y axis for displaying the gain values
set manualMaximumGainAxis 10
set manualMinimumGainAxis -30

# use autoscaling of the gain plot or manually specified range
set useManualGainRange 0

# contents of the Max/Min boxes in the Gain Axis panel (net::buildGainPanel)
set gainMaxEntry $manualMaximumGainAxis
set gainMinEntry $manualMinimumGainAxis
# what the program last put in those boxes: a box whose text still equals this was not edited
set gainMaxShown $gainMaxEntry
set gainMinShown $gainMinEntry

# in plotting the gain and phase vs frequency, use the estimated frequency (by a separate procedure)
# or otherwise the frequency which was set by the generator, in the end the differences in visualization 
# are quite minor, this option can be changed in the popup menu (right click on the gain/magnitude plot)
set useEstimatedFrequency 1

#Curve the gain/phase cursors and the -NdB line read: "meas" (current measurement) or 0-3 (reference)
set cursorSource "meas"

set minusNdB 3
set minusNdB_value -200
set minusNdB_frequency 0
#All frequencies where the curve crosses the -NdB line (net::redrawminusNdB)
set minusNdB_frequencies {}

#The -NdB crossings depend on which curve the cursors read
trace add variable ::net::cursorSource write {apply {args {after idle net::redrawminusNdB}}}

}

# net::dbg
#
# Prints a sweep debug message to the console, only when net::verbose is set (it can be turned on
# in the network analyzer's right-click menu on the gain plot)
proc net::dbg {msg} {
	if {$net::verbose} {puts $msg}
}

# net::sweepQuiet
#
# True while a sweep runs without verbose output: other modules leave out their routine console
# messages then (they are printed for every point)
proc net::sweepQuiet {} {
	return [expr {[info exists net::analyzeEnable] && $net::analyzeEnable && !$net::verbose}]
}

# net::channelDelay
#
# Delay of channel B behind channel A in seconds for the ranges the channels are on now and the
# trigger byte of the capture (net::miniChannelDelay).  0 on other devices or when the correction is
# turned off.
proc net::channelDelay {} {
	if {($::deviceType ne "mini") || !$net::correctChannelDelay} {return 0.0}
	set key [expr {($vertical::verticalIndexA > 4) ? "H" : "L"}][expr {($vertical::verticalIndexB > 4) ? "H" : "L"}]
	set delay [dict get $net::miniChannelDelay $key]
	if {[info exists scope::triggerState] && ($scope::triggerState == 3)} {
		set delay [expr {$delay + $net::miniForcedDelayChange}]
	}
	return $delay
}

proc net::toggleOpMode {} {

	#Pressing the network analyzer button while it is already showing must not rebuild it: the
	#rebuild switches the trigger to single-shot, fires a manual trigger and requests an extra
	#capture, which a running sweep then books to the wrong frequency ("Frequency mismatch")
	if {($::opMode in {Netalyzer Impedance}) && ($::opMode eq $net::activeMode) && [winfo exists .net]} {
		return
	}
	#Likewise the oscilloscope button in oscilloscope mode: switching "back" forced the trigger to
	#Auto (losing a held Single-Shot trace) and reset a strip chart recording
	if {($::opMode eq "CircuitGear") && ($net::activeMode eq "CircuitGear") && ![winfo exists .net]} {
		return
	}
	#Without a device the device-specific code (CGRMINI.tcl etc.) isn't loaded yet: setting up the
	#analyzer stopped with a Tcl error (vertical::shiftStepALow).  It can't sweep anyway.
	if {($::opMode in {Netalyzer Impedance}) && ($::deviceType eq "unknown")} {
		tk_messageBox	\
			-title "Network Analyzer"	\
			-icon warning	\
			-type ok	\
			-parent .	\
			-message "No CircuitGear is connected.\nConnect it first with Hardware > Connect..."
		set ::opMode $net::activeMode
		return
	}
	#The network analyzer needs normal sampling; leave strip chart / scan mode first (asks before
	#clearing a strip chart recording that isn't on disk).  A sweep used to wipe the recording and
	#leave the scope in strip mode with a fast timebase.
	if {($::opMode in {Netalyzer Impedance}) && ($timebase::timebaseMode ne "normal")} {
		if {![timebase::leaveStripScan "Switching to the network analyzer"]} {
			set ::opMode $net::activeMode
			return
		}
	}
	set previousMode $net::activeMode
	set net::activeMode $::opMode

	#A pending capture timeout from a previous sweep must not fire in the new mode
	after cancel $net::netTimeout

	#The reference plot buttons and gain axis panel only belong to the network analyzer, rebuilt below if needed
	destroy .netRefs
	destroy .netGain
	destroy .netCursor

	if {($::opMode == "Netalyzer") || ($::opMode == "Impedance")} {
		#A sweep sets AC coupling, its own ranges and sample rates and a 0 V trigger level; remember
		#the scope's settings to put them back when returning to the oscilloscope (the trigger
		#level comes back from the trigger cursor)
		#The generator's amplitude too: a sweep sets the amplitude slider to its maximum and moves it
		#to keep the signals in range, and leaving the analyzer sends the slider's value
		#The trigger mode too: entering sets Single-Shot and a sweep Auto; leaving used to set Auto
		#whatever it was, and Save Settings in the analyzer wrote the analyzer's
		if {$previousMode eq "CircuitGear"} {
			set ::net::scopeSettingsBefore [list $vertical::couplingA $vertical::couplingB \
				$vertical::verticalIndexA $vertical::verticalIndexB $timebase::timebaseIndex \
				$wave::amplitude $trigger::triggerMode]
		}
		#Go away, scope
		grid forget .scope
		wm withdraw .wave
		wm withdraw .digio
		#Get rid of existing network/impedance analyser controls
		destroy .net
		destroy .menubar.netView
		
		#Stop any on-going scope captures.  First the scope's scheduled requests: the next capture is
		#requested with "after 0", and a request sent after the manual trigger below would wait with
		#auto trigger off until the sweep's START turns it on, then arrive as the sweep's first point
		scope::cancelCaptureRequests
		set trigger::triggerMode "Single-Shot"
		trigger::selectTriggerMode
		trigger::manualTrigger
		
		#Remove the scope view menu
		grid remove .menubar.scopeView
		
		#Load the saved sweep settings (bode.cfg) the first time only.  Reading them on every entry
		#threw away settings changed since (without a sweep) and settings from File > Load Settings;
		#the current values are still written to bode.cfg on every START.
		net::loadSweepSettingsOnce
		#Not above what this device can measure (bode.cfg read, or settings loaded, before connecting)
		if {[string is double -strict $net::endFrequency] && ($net::endFrequency > [net::maxEndFrequency])} {
			set net::endFrequency [net::maxEndFrequency]
			set net::endValuePow [expr {log10($net::endFrequency)}]
		}

		net::buildNetalyzer
		net::buildRefButtons
		net::buildGainPanel
		net::buildCursorSourcePanel
		#Redraw any data kept from an earlier sweep now that all canvases exist
		net::update_xValues
		net::replotGain
		net::plotPhase
		net::plotRefPhase
		#A sweep keeps running through a rebuild; show START pressed and the controls locked again
		net::showStartState

	} elseif {($::opMode =="Signature")} {
		
		#Go away, other modes
		grid forget .scope
		wm withdraw .wave
		wm withdraw .digio
		
		.menubar.file configure -menu .menubar.file.sigFileMenu
		.menubar.scopeView configure -menu .menubar.scopeView.sigViewMenu
		.menubar.tools configure -menu .menubar.tools.sigToolsMenu
		.menubar.hardware configure -menu .menubar.hardware.sigHardwareMenu
		.menubar.help configure -menu .menubar.help.sigHelpMenu
		
		#Stop a running or starting sweep.  Everything it left suspended checks
		#net::sweepIsCurrent and stops by itself, so there is nothing to wait for
		net::stopSweep
		#A capture still on its way is now just a capture of the new mode
		set net::capturePending 0
		set net::status "Idle"
		destroy .net
		destroy .sig
		
		sig::buildSignature
		
		if {$::deviceType == "sig"} {
			sig::signatureMode
		}
		
		update
		
		#Make sure we are in auto trigger mode
		set trigger::triggerMode "Auto"
		trigger::selectTriggerMode
		
	} else {
		#Switch back to scope mode
		
		# IS addition, clean some variables when exiting 
		set net::minusNdB_value -200
		set net::xFreq {}
		set net::yMag {}
		set net::yPhase {}
		#quality belongs to the same points (left behind, Export wrote rows of ",,,1")
		set net::quality {}
		set net::referenceEnabled 0
		set net::referenceEnabled0 0
		set net::referenceEnabled1 0
		set net::referenceEnabled2 0
		set net::referenceEnabled3 0

		#Stop a running or starting sweep.  Everything it left suspended checks
		#net::sweepIsCurrent and stops by itself, so there is nothing to wait for
		net::stopSweep
		#A capture still on its way is now just a scope capture
		set net::capturePending 0
		set net::status "Idle"
		
		#Remove the other GUIs
		destroy .net
		destroy .sig
		
		wm deiconify .wave
		wm deiconify .digio
		
		.menubar.file configure -menu .menubar.file.filemenu
		.menubar.scopeView configure -menu .menubar.scopeView.viewMenu
		.menubar.tools configure -menu .menubar.tools.toolsMenu
		.menubar.hardware configure -menu .menubar.hardware.hardwareMenu
		.menubar.help configure -menu .menubar.help.helpMenu
		
		if {$::deviceType == "sig"} {
			sig::scopeMode
		}
		
		#A sweep left the generator at its last frequency as a sine wave, while the generator
		#window still shows the user's settings: send those again.  Before the scope captures
		#restart below: generator commands sent while a capture reply was coming in garbled it
		#("Unknown response")
		if {$previousMode in {Netalyzer Impedance}} {
			#The user's amplitude from before the analyzer (a sweep left the slider at its own)
			if {[info exists ::net::scopeSettingsBefore] && ([llength $::net::scopeSettingsBefore] > 5)} {
				set wave::amplitude [lindex $::net::scopeSettingsBefore 5]
			}
			wave::resendGenerator
		}
		#The scope's coupling, ranges, timebase and trigger mode from before the network analyzer (a
		#sweep left both channels AC coupled on its own ranges, at the sample rate of its last point)
		set restoreTriggerMode "Auto"
		if {($previousMode in {Netalyzer Impedance}) && [info exists ::net::scopeSettingsBefore]} {
			lassign $::net::scopeSettingsBefore couplingA couplingB indexA indexB timebaseIndex amplitude \
				savedTriggerMode
			unset ::net::scopeSettingsBefore
			if {$savedTriggerMode in $trigger::triggerModes} {set restoreTriggerMode $savedTriggerMode}
			set vertical::verticalIndexA $indexA
			vertical::adjustVertical .scope.verticalA A same
			set vertical::verticalIndexB $indexB
			vertical::adjustVertical .scope.verticalB B same
			set vertical::couplingA $couplingA
			vertical::updateCoupling .scope.verticalA A
			set vertical::couplingB $couplingB
			vertical::updateCoupling .scope.verticalB B
			#Sent by timebase::adjustTimebase below
			set timebase::newTimebaseIndex $timebaseIndex
		}

		#Find the "Clear plots command in the view menu and remove it"
		#set temp [.menubar.view.viewmenu index "Clear Bode Plots"]
		#.menubar.view.viewmenu delete $temp
		set trigger::triggerMode $restoreTriggerMode
		trigger::selectTriggerMode

		grid .scope -row 2 -column 0 -columnspan 2

		vertical::updateVertical
		timebase::adjustTimebase update

		#The trigger level (a sweep sets it to 0 V), after the timebase: it depends on the offsets of
		#the sample rate.  Taken from the trigger cursor, which the sweep doesn't change and a probe
		#change (Load Settings) scales along with it; the hardware level used to be restored from a
		#copy made on entering the analyzer, so after a probe change in between, the device
		#triggered at a different level than the cursor showed.
		if {$previousMode in {Netalyzer Impedance}} {
			set trigger::triggerVoltage $cursor::triggerVoltage
			cursor::reDrawTriggerCursor
			trigger::updateTriggerLevel
			#The capture adjustTimebase requested went out with the sweep's 0 V level still set.  In
			#Normal, Single-Shot or External it waits for a trigger (in Single-Shot it is the only
			#one): request it again, now armed at the user's level (a new request replaces it)
			if {$restoreTriggerMode ne "Auto"} {
				after cancel $scope::acquireId
				scope::acquireWaveform
			}
		}

		destroy .menubar.netView
		grid .menubar.scopeView -row 0 -column 1
	}
}

# net::buildRefButtons
#
# Builds the "Reference Plots" group next to "Hardware Mode" at the top of the main window.
# The buttons do the same as the View menu entries "Save Plots as Reference (n)" and
# "Show Reference Plots (n)"; the show buttons share the menu variables so both stay in sync.
proc net::buildRefButtons {} {

	labelframe .netRefs	\
		-text "Reference Plots"	\
		-relief groove	\
		-borderwidth 2

	label .netRefs.saveLabel -text "Save as:"
	label .netRefs.showLabel -text "Show:"
	grid .netRefs.saveLabel -row 0 -column 0 -sticky e -padx 2
	grid .netRefs.showLabel -row 2 -column 0 -sticky e -padx 2

	for {set n 0} {$n < 4} {incr n} {
		set refColor [set net::referenceColor$n]
		#Saving into a slot that is on screen redraws it with the new data
		button .netRefs.save$n	\
			-text "Ref ($n)"	\
			-width 6	\
			-command "net::saveReference$n"
		#Strip in the plot color of this reference, directly above its show button
		frame .netRefs.color$n	\
			-height 5	\
			-background $refColor
		#The button fills with the plot color while the reference is shown
		checkbutton .netRefs.show$n	\
			-text "Ref ($n)"	\
			-width 6	\
			-indicatoron 0	\
			-selectcolor $refColor	\
			-variable net::referenceEnabled$n	\
			-command net::toggleReference
		grid .netRefs.save$n -row 0 -column [expr {$n+1}] -padx 2 -pady 2
		grid .netRefs.color$n -row 1 -column [expr {$n+1}] -padx 2 -sticky we
		grid .netRefs.show$n -row 2 -column [expr {$n+1}] -padx 2 -pady {0 2}
	}

	grid .netRefs -in .topRow -row 0 -column 1 -sticky nsw -padx 2 -pady 2
}

# net::cursorCurve
#
# Frequencies and values (kind "mag" or "phase") of the curve the cursors and the -NdB line read,
# as chosen under "Cursors Read": the current measurement or reference 0-3.
proc net::cursorCurve {kind} {
	if {$net::cursorSource eq "meas"} {
		if {$kind eq "mag"} {
			return [list $net::xFreq $net::yMag]
		}
		return [list $net::xFreq $net::yPhase]
	}
	set n $net::cursorSource
	if {$kind eq "mag"} {
		return [list [set net::refFreq$n] [set net::refMag$n]]
	}
	return [list [set net::refFreq$n] [set net::refPhase$n]]
}

# net::buildCursorSourcePanel
#
# Builds the "Cursors Read" group in the top row of the main window.  Same setting as
# View > "Cursors Read"; each reference button fills with that reference's plot color.
proc net::buildCursorSourcePanel {} {

	labelframe .netCursor	\
		-text "Cursors Read"	\
		-relief groove	\
		-borderwidth 2

	radiobutton .netCursor.meas	\
		-text "Measurement"	\
		-indicatoron 0	\
		-selectcolor "lawn green"	\
		-variable net::cursorSource	\
		-value "meas"
	grid .netCursor.meas -row 0 -column 0 -columnspan 4 -sticky we -padx 2 -pady 2

	for {set n 0} {$n < 4} {incr n} {
		radiobutton .netCursor.ref$n	\
			-text "Ref ($n)"	\
			-width 6	\
			-indicatoron 0	\
			-selectcolor [set net::referenceColor$n]	\
			-variable net::cursorSource	\
			-value $n
		grid .netCursor.ref$n -row 1 -column $n -padx 2 -pady 2
	}

	grid .netCursor -in .topRow -row 0 -column 3 -sticky nsw -padx 2 -pady 2
}

proc net::buildNetalyzer {} {
	global osType
	variable myTicksMajorColor

	if {$::opMode=="Impedance"} {
		set labelText "Impedance Analyser"
	} else {
		set labelText "Network Analyser"
	}
	
	labelframe .net	\
		-relief groove	\
		-borderwidth 2	\
		-text $labelText	\
		-font {-weight bold -size -12}
	
	frame .net.controls
	
	frame .net.controls.inputs	\
		-relief groove	\
		-borderwidth 2
	
	label .net.controls.inputs.startLabel	\
		-text "Start Frequency"	\
		-width 20	\
		-font {-weight bold -size -12}
		
	button .net.controls.inputs.startValue	\
		-textvariable net::startFrequency	\
		-width 10	\
		-command net::setStartFrequency
	
	#Minimum frequency is 10^(-1)=0.1Hz
	set logMin -1.0
	
	#The slider positions are log10 of the frequency; up to the device's highest end frequency
	#(10 MHz on the CGR-201, 450 kHz on the CGM-101, 200 kHz on the SIG-101)
	set logLimit [expr {log10([net::maxEndFrequency])}]
	
	scale .net.controls.inputs.startFrequency	\
		-length 200		\
		-from $logMin		\
		-to $logLimit			\
		-orient horizontal	\
		-command {net::clearPlots;net::updateStartValue}	\
		-variable net::startValuePow	\
		-showvalue 0	\
		-resolution 0.01
	
	#.net.controls.inputs.startFrequency set 1.0
		
	label .net.controls.inputs.endLabel	\
		-text "End Frequency"	\
		-width 20	\
		-font {-weight bold -size -12}
	
	#puts "Text on button $net::endFrequency"
	button .net.controls.inputs.endValue	\
		-textvariable net::endFrequency	\
		-width 10	\
		-command net::setEndFrequency
	
	
		
	scale .net.controls.inputs.endFrequency	\
		-length 200		\
		-from $logMin		\
		-to $logLimit		\
		-orient horizontal	\
		-command {net::clearPlots;net::updateEndValue}	\
		-variable net::endValuePow	\
		-showvalue 0	\
		-resolution 0.01
		
	label .net.controls.inputs.stepLabel	\
		-text "Frequency Step"	\
		-width 20	\
		-font {-weight bold -size -12}
		
	button .net.controls.inputs.stepValue	\
		-textvariable net::frequencyLogStep	\
		-width 10	\
		-command net::setFrequencyStep
		
	scale .net.controls.inputs.frequencyStep	\
		-length 200		\
		-orient horizontal	\
		-showvalue 0
	#Set up the scale parameters	
	net::selectStepMode
	
	frame .net.controls.inputs.stepMode
		
	radiobutton .net.controls.inputs.stepMode.log	\
		-text "Logarithmic"	\
		-value "log"	\
		-variable net::stepChoice	\
		-command net::selectStepChoice

	#Same number of points in every part of a decade (100-200 Hz as many as 900-1000 Hz)
	radiobutton .net.controls.inputs.stepMode.decade	\
		-text "Per Decade"	\
		-value "decade"	\
		-variable net::stepChoice	\
		-command net::selectStepChoice

	radiobutton .net.controls.inputs.stepMode.linear	\
		-text "Linear"	\
		-value "linear"	\
		-variable net::stepChoice	\
		-command net::selectStepChoice

	grid .net.controls.inputs.stepMode.log -row 0 -column 0
	grid .net.controls.inputs.stepMode.decade -row 0 -column 1
	grid .net.controls.inputs.stepMode.linear -row 0 -column 2
		
	label .net.controls.inputs.waveAmpLabel	\
		-text "Max Waveform Amplitude"	\
		-font {-weight bold -size -12}
	
	label .net.controls.inputs.waveAmpValue	\
		-textvariable net::maxAmplitude	\
		-width 10
	
	scale .net.controls.inputs.waveAmp	\
		-from 0	\
		-to 100	\
		-variable net::maxAmplitude	\
		-orient horizontal	\
		-length 200		\
		-showvalue 0	\
		-tickinterval 25	\
		-resolution 1
	
	frame .net.controls.inputs.buttons
		
	button .net.controls.inputs.buttons.start	\
		-text "START"		\
		-width 8			\
		-height 2			\
		-command net::startSweep
		
	button .net.controls.inputs.buttons.stop	\
		-text "STOP"		\
		-width 8			\
		-height 2			\
		-command net::stopSweep

	grid .net.controls.inputs.buttons.start -row 0 -column 0
	grid .net.controls.inputs.buttons.stop -row 0 -column 1
		
	grid .net.controls.inputs.startLabel -row 0 -column 0 -sticky w
	grid .net.controls.inputs.startValue -row 0 -column 1
	grid .net.controls.inputs.startFrequency -row 1 -column 0 -columnspan 2
	
	grid .net.controls.inputs.endLabel -row 2 -column 0 -sticky w
	grid .net.controls.inputs.endValue -row 2 -column 1
	grid .net.controls.inputs.endFrequency -row 3 -column 0 -columnspan 2
	
	grid .net.controls.inputs.stepLabel -row 4 -column 0 -sticky w
	grid .net.controls.inputs.stepValue -row 4 -column 1
	grid .net.controls.inputs.frequencyStep -row 5 -column 0 -columnspan 2
	grid .net.controls.inputs.stepMode -row 6 -column 0 -columnspan 2
	
	grid .net.controls.inputs.waveAmpLabel -row 7 -column 0
	grid .net.controls.inputs.waveAmpValue -row 7 -column 1
	grid .net.controls.inputs.waveAmp -row 8 -column 0 -columnspan 2
	
	grid .net.controls.inputs.buttons -row 9 -column 0 -columnspan 2

	
	frame .net.controls.readouts	\
		-relief groove	\
		-borderwidth 2
		
	label .net.controls.readouts.frequencyLabel	\
		-text "Current Frequency:"
	
	label .net.controls.readouts.frequency	\
		-textvariable net::currentFrequencyDisplay	\
		-width 10	\
		-relief sunken
		
	label .net.controls.readouts.chALabel	\
		-text "Channel A Preamp:"
	
	label .net.controls.readouts.chA	\
		-textvariable net::chAScale	\
		-width 10	\
		-relief sunken
		
	label .net.controls.readouts.chBLabel	\
		-text "Channel B Preamp:"
		
	label .net.controls.readouts.chB	\
		-textvariable net::chBScale	\
		-width 10	\
		-relief sunken
		
	label .net.controls.readouts.ampLabel	\
		-text "Waveform Amplitude (%):"
		
	label .net.controls.readouts.amp	\
		-textvariable wave::amplitude	\
		-width 10	\
		-relief sunken
		
	label .net.controls.readouts.stateLabel	\
		-text "Analyzer Status:"
		
	label .net.controls.readouts.state		\
		-textvariable net::status		\
		-width 10	\
		-relief sunken

	label .net.controls.readouts.debugLabel1	\
		-text "Requesting Freq.:"
	label .net.controls.readouts.debug1	\
		-textvariable net::debugField1	\
		-width 10	\
		-relief sunken
	
	label .net.controls.readouts.debugLabel2	\
		-text "Processing Freq.:"
	label .net.controls.readouts.debug2	\
		-textvariable net::debugField2	\
		-width 10	\
		-relief sunken

	grid .net.controls.readouts.frequencyLabel -row 0 -column 0
	grid .net.controls.readouts.frequency -row 0 -column 1
	grid .net.controls.readouts.chALabel -row 1 -column 0
	grid .net.controls.readouts.chA -row 1 -column 1
	grid .net.controls.readouts.chBLabel -row 2 -column 0
	grid .net.controls.readouts.chB -row 2 -column 1
	grid .net.controls.readouts.ampLabel -row 3 -column 0
	grid .net.controls.readouts.amp -row 3 -column 1
	grid .net.controls.readouts.stateLabel -row 4 -column 0
	grid .net.controls.readouts.state -row 4 -column 1
	
	# IS mod
	grid .net.controls.readouts.debugLabel1 -row 5 -column 0
	grid .net.controls.readouts.debug1 -row 5 -column 1
	grid .net.controls.readouts.debugLabel2 -row 6 -column 0
	grid .net.controls.readouts.debug2 -row 6 -column 1

	grid .net.controls.inputs -row 0 -column 0 -pady 10
	grid .net.controls.readouts -row 1 -column 0 -padx 5 -pady 10 
	
	#Frame for impedance analyzer build out resistor
	frame .net.buildout	\
		-relief groove	\
		-borderwidth 2
	
	label .net.buildout.title	\
		-text "Select Buildout Resistance:"
	
	ttk::combobox .net.buildout.resistorValue	\
		-justify center	\
		-textvariable net::buildOutResistorUnicode	\
		-values $net::buildOutResistorValues	\
		-width 10
	
	grid .net.buildout.title -row 0 -column 0
	grid .net.buildout.resistorValue -row 1 -column 0
	
	#Frame for graphs
	frame .net.graphs	\
		-relief groove	\
		-borderwidth 2
	
	#Magnitude Response Canvas
	canvas .net.graphs.mag	\
		-width [expr {$net::plotWidth+$net::leftBorder+$net::rightBorder}]	\
		-height [expr {$net::plotHeight+$net::topBorder+$net::bottomBorder}]	\
		-background "dark slate gray"	\
		-borderwidth 2
		

	#Phase Response Canvas
	canvas .net.graphs.phase	\
		-width [expr {$net::plotWidth+$net::leftBorder+$net::rightBorder}]	\
		-height [expr {$net::plotHeight+$net::topBorder+$net::bottomBorder}]	\
		-background "dark slate gray"	\
		-borderwidth 2
		
	label .net.graphs.gripper	\
		-image $net::gripperImage
	
	bind .net.graphs.gripper <Button-1> {set net::gripperStart [list %X %Y]}
	bind .net.graphs.gripper <B1-Motion> {net::moveGripper %X %Y}
		
	#Draw the gain and phase axis lines
	net::drawAxisLines
	net::yScale phase
	
	grid .net.graphs.mag -row 0 -column 0
	grid .net.graphs.phase -row 1 -column 0
	grid .net.graphs.gripper -row 1 -column 0 -sticky se -ipadx 0 -ipady 0 -padx 0 -pady 0
	
	#Cursors
	bind .net.graphs.mag <Enter> {.net.graphs.mag configure -cursor crosshair}
	bind .net.graphs.phase <Enter> {.net.graphs.phase configure -cursor crosshair}
	bind .net.graphs.mag <Motion> {net::updateMagCursor %x %y}
	bind .net.graphs.phase <Motion> {net::updatePhaseCursor %x %y}
	bind .net.graphs.mag <Leave> {.net.graphs.mag delete magCursor}
	bind .net.graphs.phase <Leave> {.net.graphs.phase delete phaseCursor}
	bind .net.graphs.mag <Button-1> {net::minusNdB %x %y}


	#Frame for scope display
	frame .net.scope	\
		-relief groove	\
		-borderwidth 2
		
	label .net.scope.title	\
		-text "Oscilloscope Display"	\
		-font {-weight bold -size 10}
		
	canvas .net.scope.display	\
		-width $net::scopePlotWidth	\
		-height  $net::scopePlotHeight	\
		-background black
		
	grid .net.scope.title -row 0 -column 0
	grid .net.scope.display -row 1 -column 0
	
	if {$::opMode == "Impedance"} {
		grid .net.buildout -row 0 -column 0
	}
	grid .net.controls -row 0 -column 0
	grid .net.graphs -row 0 -column 1 -rowspan 2 -padx 10
	grid .net.scope -row 1 -column 0 -rowspan 2
	
	grid .net -row 2 -column 0 -padx 5 -columnspan 2
	
	#View menu for the network analyzer
	#View Menu
	menubutton .menubar.netView \
		-text "View"	\
		-menu .menubar.netView.viewMenu
	menu .menubar.netView.viewMenu -tearoff 0
	if {$osType == "windows"} {
		.menubar.netView.viewMenu add command	\
			-label "Debug Console"	\
			-command {console show}
	}
	#Command to clear bode plots
	.menubar.netView.viewMenu add command	\
		-label "Clear Bode Plots"	\
		-command {net::clearMeasurement}
	#Command to select scientific notation
	.menubar.netView.viewMenu add check	\
		-label "Scientific Notation"	\
		-variable net::scientificNotation	\
		-command net::drawXScale
	# IS addition, the cursors read the measurement or one of the reference plots
	# (same setting as the "Cursors Read" group in the top bar, net::buildCursorSourcePanel)
	menu .menubar.netView.viewMenu.cursorSource -tearoff 0
	.menubar.netView.viewMenu.cursorSource add radiobutton	\
		-label "Measurement"	\
		-variable net::cursorSource	\
		-value "meas"
	for {set n 0} {$n < 4} {incr n} {
		.menubar.netView.viewMenu.cursorSource add radiobutton	\
			-label "Ref ($n)"	\
			-variable net::cursorSource	\
			-value $n
	}
	.menubar.netView.viewMenu add cascade	\
		-label "Cursors Read"	\
		-menu .menubar.netView.viewMenu.cursorSource
	grid .menubar.netView -row 0 -column 1
	#Command to save current plot as reference plot
	.menubar.netView.viewMenu add separator
	# .menubar.netView.viewMenu add command	\
	# 	-label "Save Plots as Reference"	\
	# 	-command net::saveReference
	.menubar.netView.viewMenu add command	\
		-label "Save Plots as Reference (0)"	\
		-command net::saveReference0
	.menubar.netView.viewMenu add command	\
		-label "Save Plots as Reference (1)"	\
		-command net::saveReference1
	.menubar.netView.viewMenu add command	\
		-label "Save Plots as Reference (2)"	\
		-command net::saveReference2
	.menubar.netView.viewMenu add command	\
		-label "Save Plots as Reference (3)"	\
		-command net::saveReference3
	.menubar.netView.viewMenu add separator

	#Command to select reference plot
	# .menubar.netView.viewMenu add check	\
	# 	-label "Show Reference Plots"		\
	# 	-variable net::referenceEnabled	\
	# 	-command net::toggleReference
	.menubar.netView.viewMenu add check	\
		-label "Show Reference Plots (0)"		\
		-variable net::referenceEnabled0	\
		-command net::toggleReference
	.menubar.netView.viewMenu add check	\
		-label "Show Reference Plots (1)"		\
		-variable net::referenceEnabled1	\
		-command net::toggleReference
	.menubar.netView.viewMenu add check	\
		-label "Show Reference Plots (2)"		\
		-variable net::referenceEnabled2	\
		-command net::toggleReference
	.menubar.netView.viewMenu add check	\
		-label "Show Reference Plots (3)"		\
		-variable net::referenceEnabled3	\
		-command net::toggleReference
	
	net::drawXScale

	#Pop up window for selecting phsae offset
	menu .net.graphs.phase.popup -tearoff 0
	.net.graphs.phase.popup add radiobutton	\
		-label "Phase Axis: \[+360,0\]"	\
		-variable net::phaseOffset	\
		-value 360	\
		-command {net::yScale phase}
	.net.graphs.phase.popup add radiobutton	\
		-label "Phase Axis: \[+270,-90\]"	\
		-variable net::phaseOffset	\
		-value 270	\
		-command {net::yScale phase}
	.net.graphs.phase.popup add radiobutton	\
		-label "Phase Axis: \[+180,-180\]"	\
		-variable net::phaseOffset	\
		-value 180	\
		-command {net::yScale phase}
	.net.graphs.phase.popup add radiobutton	\
		-label "Phase Axis: \[+90,-270\]"	\
		-variable net::phaseOffset	\
		-value 90	\
		-command {net::yScale phase}
	.net.graphs.phase.popup add radiobutton	\
		-label "Phase Axis: \[0, -360\]"	\
		-variable net::phaseOffset	\
		-value 0	\
		-command {net::yScale phase}
	.net.graphs.phase.popup add separator
	.net.graphs.phase.popup add checkbutton	\
		-label "Correct Channel B Delay (CGM-101, next sweep)"	\
		-variable net::correctChannelDelay

	if {$::osType == "Darwin"} {
		bind .net.graphs.phase <Button-2> {+tk_popup .net.graphs.phase.popup %X %Y}
	} else {
		bind .net.graphs.phase <Button-3> {+tk_popup .net.graphs.phase.popup %X %Y}
	}

	#Pop-up Menu for magnitue plot
	menu .net.graphs.mag.popup -tearoff 0
	.net.graphs.mag.popup add checkbutton	\
		-label "Peak Detection"	\
		-variable net::resonantEnable	\
		-command net::findResonantPeak

	#IS addition
	.net.graphs.mag.popup add checkbutton	\
		-label "Use Estimated Frequency"	\
		-variable net::useEstimatedFrequency

	.net.graphs.mag.popup add checkbutton	\
		-label "Sweep Details in Console (slower)"	\
		-variable net::verbose

	.net.graphs.mag.popup add command	\
		-label "Set N for -NdB line"	\
		-command net::setMinusNdB
	
	.net.graphs.mag.popup add command	\
		-label "Gain Axis Max"	\
		-command net::setGainMaxAxis

	.net.graphs.mag.popup add command	\
		-label "Gain Axis Min"	\
		-command net::setGainMinAxis

	.net.graphs.mag.popup add command	\
		-label "Reset Gain Min/Max"	\
		-command {
			set net::useManualGainRange 0
			net::plotMag
			net::plotRefMag
		}

	if {$::osType == "Darwin"} {
		bind .net.graphs.mag <Button-2> {+tk_popup .net.graphs.mag.popup %X %Y}
	} else {
		bind .net.graphs.mag <Button-3> {+tk_popup .net.graphs.mag.popup %X %Y}
	}
}

# IS addition, set minusNdB
proc net::setMinusNdB {} {
	#Own dialog name: sharing "newFstart" with Set Start Frequency could show that dialog's label
	set ndbs [Dialog_Prompt newMinusNdB "Value N for minus NdB line:"]

	if {$ndbs == ""} {return}
	#Every redraw (also during a sweep) calculates with N, so only accept a usable number.
	#"string is double" also accepts Inf and NaN (NaN <= 0 is false), which made the line vanish.
	if {![string is double -strict $ndbs] || !($ndbs == $ndbs) || !($ndbs > 0) || !($ndbs <= 200)} {
		tk_messageBox	\
			-title "Invalid Value"	\
			-icon warning	\
			-type ok	\
			-message "N must be a number of dB above 0 and up to 200, for example 3."
		return
	}
	set net::minusNdB $ndbs
	net::redrawminusNdB
}

# IS addition, set min value for the Y axis
proc net::setGainMinAxis {} {

	set newMinGain [Dialog_Prompt newFstart "Min Gain Value for Y-axis:"]

	if {$newMinGain == ""} {return}
	net::setManualGainRange $net::manualMaximumGainAxis $newMinGain
}

# IS addition, set min value for the Y axis
proc net::setGainMaxAxis {} {

	set newMaxGain [Dialog_Prompt newFstart "Max Gain Value for Y-axis:"]

	if {$newMaxGain == ""} {return}
	net::setManualGainRange $newMaxGain $net::manualMinimumGainAxis
}

# net::formatGainValue
#
# dB value as text for the gain axis and the Gain Axis panel: 10, -2.5
proc net::formatGainValue {value} {
	if {abs($value-round($value)) < 1e-9} {
		return [expr {round($value)}]
	}
	return [format "%g" $value]
}

# net::replotGain
#
# Redraws the gain axis, the gain curve and any reference curves on screen in the current range
proc net::replotGain {} {
	if {![winfo exists .net.graphs.mag]} {return}
	#plotMag only redraws the axis once there are two points, so draw it here as well
	net::yScale mag
	net::plotMag
	if {$net::referenceEnabled0 || $net::referenceEnabled1 || $net::referenceEnabled2 || $net::referenceEnabled3} {
		net::plotRefMag
	}
	net::redrawminusNdB
}

# net::setManualGainRange
#
# Switches off Autorange and shows the gain plot between minGain and maxGain (dB).
# Returns 1 when the range was accepted.
proc net::setManualGainRange {maxGain minGain} {
	#"string is double" also accepts Inf, NaN and 1e999 (= Inf).  Those broke every later redraw of
	#the gain plot, and a huge finite value (1e300) made the grid drawing loop practically forever,
	#so only finite values within +-1000 dB are taken ($v == $v is false for NaN)
	foreach v [list $maxGain $minGain] {
		if {![string is double -strict $v] || !($v == $v) || !(abs($v) <= 1000)} {
			tk_messageBox -title "Gain Axis" -icon warning -type ok	\
				-message "The gain axis limits must be numbers between -1000 and 1000 dB."
			return 0
		}
	}
	if {$maxGain <= $minGain} {
		tk_messageBox -title "Gain Axis" -icon warning -type ok	\
			-message "The maximum must be larger than the minimum."
		return 0
	}
	set net::manualMaximumGainAxis $maxGain
	set net::manualMinimumGainAxis $minGain
	set net::useManualGainRange 1
	net::replotGain
	return 1
}

# net::applyGainEntries
#
# Called when Enter is pressed in, or focus leaves, a box of the Gain Axis panel
proc net::applyGainEntries {} {
	#Leaving or pressing Enter in a box the user did not edit must not switch Autorange off
	#(the text is compared with what the program last showed there, not with the range in use,
	#which autorange may have changed meanwhile)
	if {($net::gainMaxEntry eq $net::gainMaxShown) && ($net::gainMinEntry eq $net::gainMinShown)} {
		return
	}
	#The warning dialog for a bad value takes the focus, which runs this again via <FocusOut>
	if {[info exists ::net::applyingGain]} {return}
	set ::net::applyingGain 1
	set maxGain [string trim $net::gainMaxEntry]
	set minGain [string trim $net::gainMinEntry]
	#Accepted or rejected, afterwards both boxes show the range in use
	set failed [catch {net::setManualGainRange $maxGain $minGain} msg opts]
	unset ::net::applyingGain
	net::showGainRange $net::manualMaximumGainAxis $net::manualMinimumGainAxis 1
	if {$failed} {return -options $opts $msg}
}

# net::showGainRange
#
# Puts the gain axis range in the Max/Min boxes.  A box the user is editing (it has the focus and
# its text differs from what was last shown) is left alone, unless force is set.
proc net::showGainRange {top bottom {force 0}} {
	set focusWidget [focus]
	foreach box {max min} value [list $top $bottom] var {gainMaxEntry gainMinEntry} shown {gainMaxShown gainMinShown} {
		set editing [expr {($focusWidget eq ".netGain.$box") && ([set net::$var] ne [set net::$shown])}]
		if {$force || !$editing} {
			set text [net::formatGainValue $value]
			set net::$var $text
			set net::$shown $text
		}
	}
}

# net::buildGainPanel
#
# Builds the "Gain Axis (dB)" group in the top row of the main window, next to the reference
# plot buttons.  Autorange is the existing useManualGainRange switch (pressed = automatic), so it
# stays in sync with "Reset Gain Min/Max" in the gain plot's right-click menu.
proc net::buildGainPanel {} {

	net::showGainRange $net::manualMaximumGainAxis $net::manualMinimumGainAxis 1

	labelframe .netGain	\
		-text "Gain Axis (dB)"	\
		-relief groove	\
		-borderwidth 2

	label .netGain.maxLabel -text "Max:"
	entry .netGain.max	\
		-width 6	\
		-justify right	\
		-textvariable net::gainMaxEntry
	label .netGain.minLabel -text "Min:"
	entry .netGain.min	\
		-width 6	\
		-justify right	\
		-textvariable net::gainMinEntry
	checkbutton .netGain.auto	\
		-text "Autorange"	\
		-indicatoron 0	\
		-width 9	\
		-variable net::useManualGainRange	\
		-onvalue 0	\
		-offvalue 1	\
		-command net::replotGain

	foreach box {.netGain.max .netGain.min} {
		bind $box <Return> net::applyGainEntries
		bind $box <KP_Enter> net::applyGainEntries
		bind $box <FocusOut> net::applyGainEntries
	}

	grid .netGain.maxLabel -row 0 -column 0 -sticky e -padx 2
	grid .netGain.max -row 0 -column 1 -padx 2 -pady 2
	grid .netGain.minLabel -row 1 -column 0 -sticky e -padx 2
	grid .netGain.min -row 1 -column 1 -padx 2 -pady 2
	grid .netGain.auto -row 0 -column 2 -rowspan 2 -sticky ns -padx 4 -pady 2

	grid .netGain -in .topRow -row 0 -column 2 -sticky nsw -padx 2 -pady 2
}

# net::roundFrequency
#
# One decimal is fine from 10 Hz up, but below that it merges neighbouring values
# (0.1 Hz and 0.126 Hz both became "0.1"), so keep 3 significant digits there
proc net::roundFrequency {frequency} {
	if {$frequency < 10} {
		return [format %.3g $frequency]
	}
	return [format %.1f $frequency]
}

# net::checkFrequencyRange
#
# bode.cfg and Load Settings can contain a range the GUI would never allow
# (end at or below start, or non-numbers); fall back to the defaults then
proc net::checkFrequencyRange {} {
	if {[string is double -strict $net::startFrequency] && [string is double -strict $net::endFrequency]
			&& ($net::startFrequency > 0) && ($net::endFrequency > $net::startFrequency)} {
		return 1
	}
	puts "Invalid sweep range ($net::startFrequency to $net::endFrequency Hz), using defaults"
	set net::startFrequency 100
	set net::endFrequency 200E3
	set net::startValuePow [expr {log10($net::startFrequency)}]
	set net::endValuePow [expr {log10($net::endFrequency)}]
	return 0
}

# net::axisStartDecade / net::axisDecadeSpan
#
# The log frequency axis starts at the decade of the start frequency and ends exactly at the end
# frequency.  Both are worked out from the frequencies themselves: the slider positions
# (startValuePow/endValuePow) are rounded to 0.01 decade by Tk, which put the end point off the
# plot for narrow ranges and made the span 0 (division by zero) for ranges inside one 0.01 step.
proc net::axisStartDecade {} {
	return [expr {int(floor(log10($net::startFrequency) + 1e-9))}]
}

proc net::axisDecadeSpan {} {
	set span [expr {log10($net::endFrequency) - [net::axisStartDecade]}]
	if {!($span > 0.001)} {set span 0.001}
	return $span
}

# net::sliderShowsFrequency
#
# True when the slider value pow is just the frequency rounded to the slider's 0.01 decade steps.
# Tk rounds (and reports) the slider value when the slider is created or its variable is set; that
# must not replace the exact frequency (e.g. 200 kHz by 199.5 kHz).  Moving the slider always
# changes the value by more than this.
proc net::sliderShowsFrequency {pow freq} {
	if {![string is double -strict $freq] || !($freq > 0)} {return 0}
	return [expr {abs(log10($freq) - $pow) <= 0.0050001}]
}

proc net::updateStartValue {dummy} {

	if {![net::sliderShowsFrequency $net::startValuePow $net::startFrequency]} {
		if {$net::startValuePow >= $net::endValuePow} {
			set net::startValuePow [expr {$net::endValuePow-0.1}]
		}
		set net::startFrequency [net::roundFrequency [expr {pow(10,$net::startValuePow)}]]
	}

	net::drawXScale

	#IS addition 
	net::update_xValues
	net::plotMag
	net::plotPhase
	net::plotRefMag
	net::plotRefPhase
	net::redrawminusNdB
}

proc net::updateEndValue {dummy} {

	if {![net::sliderShowsFrequency $net::endValuePow $net::endFrequency]} {
		if {$net::endValuePow <= $net::startValuePow} {
			set net::endValuePow [expr {$net::startValuePow+0.1}]
		}
		set net::endFrequency [net::roundFrequency [expr {pow(10,$net::endValuePow)}]]
	}
	
	net::drawXScale
	
	#IS addition 
	net::update_xValues
	net::plotMag
	net::plotPhase
	net::plotRefMag
	net::plotRefPhase
	net::redrawminusNdB
}

# net::formatTickLabel
#
# Text for a frequency label on the log x-axis: 0.1/0.2/0.5 below 1 Hz, whole numbers above,
# and 1k/2k/... from 1 kHz up when the "Scientific Notation" view option is on
proc net::formatTickLabel {frequency} {
	if {$frequency < 1} {
		return [format "%g" $frequency]
	}
	set frequency [expr {round($frequency)}]
	if {$net::scientificNotation && ($frequency >= 1000000)} {
		return "[format "%g" [expr {$frequency/1000000.0}]]M"
	}
	if {$net::scientificNotation && ($frequency >= 1000)} {
		return "[format "%g" [expr {$frequency/1000.0}]]k"
	}
	return $frequency
}

proc net::drawXScale {} {
	variable testFrequencies
	variable myTicksMajorColor

	if {![winfo exists .net.graphs.mag]} {return}

	.net.graphs.mag delete xScaleTag
	.net.graphs.phase delete xScaleTag
	
	if {$net::frequencyStepMode == "log"} {
	
		#Determine which decade the start frequency is in
		set startDecade [net::axisStartDecade]
		
		#Determine which decade the end frequency is in
		set endDecade [expr {floor(log10($net::endFrequency))}]

		#Determine how many decades we are going to span
		#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
		set decadeSpan [net::axisDecadeSpan]
		
		puts "Frequency in decades: $startDecade $endDecade $decadeSpan"
		
		set decadeWidth [expr {$net::plotWidth/$decadeSpan}]

		#Right-hand end of the axis; no ticks or labels past it (small margin for rounding)
		set axisEndFrequency [expr {$net::endFrequency*1.0001}]
		#The end of the axis gets its own gridline and label (drawn below), so regular
		#labels closer to it than this many pixels are left out to avoid overlapping
		set endX [expr {$net::leftBorder+$net::plotWidth}]
		set endLabelGap 30

		for {set decade $startDecade} {$decade <=[expr {$endDecade+1}]} {incr decade} {
			if {pow(10,$decade) > $axisEndFrequency} {break}
			set tickText [net::formatTickLabel [expr {pow(10,$decade)}]]
			set decadeX [expr {$net::leftBorder + (log(pow(10,$decade)/pow(10,$startDecade)))/log(10)*$decadeWidth }]
			if {$endX-$decadeX >= $endLabelGap} {
				.net.graphs.mag create text 	\
					$decadeX [expr {$net::plotHeight+$net::topBorder +10}]	\
					-text $tickText	\
					-font {-size 10}	\
					-tag xScaleTag \
					-fill white

				#IS addition, added frequency scale (Major ticks) to the phase plot
				.net.graphs.phase create text 	\
					$decadeX [expr {$net::plotHeight+$net::topBorder +10}]	\
					-text $tickText	\
					-font {-size 10}	\
					-tag xScaleTag \
					-fill white
			}

			for {set i 1} {$i < 10} {incr i} {
				#x location of tick
				set frequency [expr {$i*pow(10,$decade)}]
				if {$frequency > $axisEndFrequency} {break}
				set currentX [expr {$::net::leftBorder+(log($frequency/pow(10,$startDecade)))/log(10)*$decadeWidth}]
				set currentX [expr {round($currentX)}]
				.net.graphs.mag create line \
					$currentX $net::topBorder		\
					$currentX [expr {$net::plotHeight+$net::topBorder + 3}]	\
					-tag xScaleTag \
					-fill $myTicksMajorColor


				# IS addition change to show in k's
				set frequency_label [net::formatTickLabel $frequency]

				# IS addition, show extra values for the frequency, not only the Majotr Ticks
				# Only 2, 3 and 5 times the decade are labelled (with 1 from the decade label above),
				# 4 sits too close to 3 and 5 and the labels overlap
				if {($i == 2 || $i == 3 || $i == 5) && ($endX-$currentX >= $endLabelGap)} {
					.net.graphs.mag create text 	\
						$currentX [expr {$net::plotHeight+$net::topBorder +10}]	\
				    -text $frequency_label	\
				    -font {-size 10}	\
				    -tag xScaleTag \
				    -fill white

				    .net.graphs.phase create text 	\
						$currentX [expr {$net::plotHeight+$net::topBorder +10}]	\
				    -text $frequency_label	\
				    -font {-size 10}	\
				    -tag xScaleTag \
				    -fill white
				}	

				.net.graphs.phase create line	\
					$currentX $net::topBorder	\
					$currentX [expr {$net::plotHeight+$net::topBorder + 3}]	\
					-tag xScaleTag \
					-fill $myTicksMajorColor
			}
		}

		#Gridline, tick and label at the end of the axis.  The label is rounded to 3 significant
		#figures, because the end slider rarely lands exactly on e.g. 200 kHz (199526 Hz -> 200k)
		set endText [net::formatTickLabel [expr {double([format "%.3g" $net::endFrequency])}]]
		foreach graph {.net.graphs.mag .net.graphs.phase} {
			$graph create line	\
				$endX $net::topBorder	\
				$endX [expr {$net::plotHeight+$net::topBorder + 3}]	\
				-tag xScaleTag \
				-fill $myTicksMajorColor
			$graph create text	\
				$endX [expr {$net::plotHeight+$net::topBorder +10}]	\
				-text $endText	\
				-font {-size 10}	\
				-tag xScaleTag \
				-fill white
		}
	
	} else {
	
		#set startFrequency [expr {pow(10,$net::startValuePow)}]
		puts "Start frequency is $net::startFrequency"
		
		#set endFrequency [expr {pow(10,$net::endValuePow)}]
		puts "End frequency is $net::endFrequency"
	
		#Count the 11 ticks with an integer: stepping a float by (end-start)/10 never ends
		#when start equals end and can drop the last tick through rounding
		set span [expr {double($net::endFrequency-$net::startFrequency)}]
		if {$span <= 0} {return}
		for {set j 0} {$j <= 10} {incr j} {
			set i [expr {$net::startFrequency + $span*$j/10.0}]
		
			set currentX [expr {$net::leftBorder + $net::plotWidth*$j/10.0}]
			
			if {$i > 1E6} {
				set tickText [format "%3.3f" [expr $i/1E6]]
				append tickText "M"
			} elseif { $i > 1E3} {
				set tickText [format "%3.3f" [expr $i/1E3]]
				append tickText "k"
			} else {
				set tickText [format "%3.3f" $i]
			}
			
			.net.graphs.mag create text	\
				$currentX [expr {$net::plotHeight+$net::topBorder + 10}]	\
				-text $tickText	\
				-font {-size 8}	\
				-tag xScaleTag \
				-fill "white"
			.net.graphs.phase create text	\
				$currentX [expr {$net::plotHeight+$net::topBorder + 10}]	\
				-text $tickText	\
				-font {-size 8}	\
				-tag xScaleTag \
				-fill "white"

			.net.graphs.mag create line \
  					$currentX $net::topBorder		\
  					$currentX [expr {$net::plotHeight+$net::topBorder + 3}]	\
  					-tag xScaleTag \
  					-fill $myTicksMajorColor
			.net.graphs.phase create line	\
  					$currentX $net::topBorder	\
  					$currentX [expr {$net::plotHeight+$net::topBorder+3}]	\
  					-tag xScaleTag \
  					-fill $myTicksMajorColor
		
		}
	
	
	}
	
	# IS addition, not clear why I put it here
	# if {$net::referenceEnabled} {
	# 	net::plotRefMag
	# 	net::plotRefPhase
	# }
	
}

# net::startSweep
#
# START button.  Ignored while a sweep is running or starting: a second net::analyze would restart
# the sweep while the previous capture is still on its way.
proc net::startSweep {} {
	if {$net::analyzeEnable || $net::sweepStarting} {return}

	#The stopped sweep may still have a capture on its way; wait for it (scope::processData drops it
	#and clears capturePending) so it can't be taken for this sweep's first point
	if {$net::capturePending} {
		set net::sweepStarting 1
		set net::status "Waiting for last capture"
		set timer [after [expr {12000 + round(3000.0/$net::currentFrequency)}] {set scope::pendingCaptures 0; set net::capturePending 0}]
		vwait net::capturePending
		after cancel $timer
		#STOP pressed or the mode changed while waiting
		if {!$net::sweepStarting || ($::opMode ni {Netalyzer Impedance})} {
			set net::sweepStarting 0
			return
		}
		set net::sweepStarting 0
	}

	set net::analyzeEnable 1
	#An error while starting must not leave the sweep marked as running (START would then be
	#ignored and the controls stay disabled until STOP): stop it, then report the error as usual
	if {[catch {
		net::saveSweepParameterSettings
		net::analyze
	} msg opts]} {
		set net::analyzeEnable 0
		after cancel $net::netTimeout
		set net::capturePending 0
		set net::status "Idle"
		return -options $opts $msg
	}
}

# net::sweepIsCurrent
#
# The sweep code calls update to keep the window responsive, so STOP and START can run in the
# middle of it.  Code that was paused there must not carry on for a stopped or replaced sweep:
# it would change the generator or sample rate under the new sweep, or request an extra capture.
proc net::sweepIsCurrent {gen} {
	return [expr {$net::analyzeEnable && ($gen == $net::sweepGeneration)}]
}

# net::continueSweep
#
# Measures the current point (again) for sweep generation gen, unless that sweep has been stopped
# or replaced in the meantime
proc net::continueSweep {gen} {
	if {![net::sweepIsCurrent $gen]} {return}
	net::analyzeFrequency [lindex $net::testFrequencies $net::testFrequencyIndex]
}

# net::stopSweep
#
# STOP button
proc net::stopSweep {} {
	set net::analyzeEnable 0
	after cancel $net::netTimeout
	if {$net::sweepStarting} {
		set net::sweepStarting 0
		set net::status "Idle"
		#Wake the waiting START (net::startSweep): writing the variable it waits on ends its vwait
		set net::capturePending $net::capturePending
	}
	#Also a sweep start waiting for older captures (net::analyze)
	set scope::pendingCaptures $scope::pendingCaptures
}

proc net::analyze {} {
	variable testFrequencies
	variable testFrequencyIndex
	variable currentFrequency
	
	#A new sweep: anything still running for an earlier one stops at its next check
	set gen [incr net::sweepGeneration]
	#The first point sets the sample rate and AC coupling in any case (net::adjustSampleRate,
	#net::analyzeFrequency); later points only when they change
	set net::sweepRateSet 0
	set net::sweepCouplingSet 0

	if {$net::maxAmplitude == 0} {
		tk_messageBox		\
			-title "Amplitude Warning"	\
			-message "Please set the maximum waveform amplitude above 0%"	\
			-type ok	\
			-icon warning
		#The sweep did not start, so release the START button
		set net::analyzeEnable 0
		return
	}
	
	#A zero-width range or a step that never advances would make the frequency loops run forever
	set badStep [expr {($net::frequencyStepMode eq "log")
		? ($net::stepChoice ne "decade") && !($net::frequencyLogStep > 1)
		: !($net::frequencyLinStep > 0)}]
	if {![net::checkFrequencyRange] || $badStep} {
		tk_messageBox		\
			-title "Sweep Settings"	\
			-message "The end frequency must be above the start frequency and the frequency step must be valid."	\
			-type ok	\
			-icon warning
		set net::analyzeEnable 0
		return
	}

	set net::status "Analyzing"
	
	#Put the scope in normal triggger mode
	set trigger::triggerMode "Auto"
	#Leaving Single-Shot would make selectTriggerMode request a capture of its own; the sweep
	#requests its own captures, so pretend we were already in Auto
	set trigger::previousTriggerMode "Auto"
	trigger::selectTriggerMode
	
	#Set up lists to hold the results of the analysis
	set net::xFreq {}
	set net::yMag {}
	set net::yPhase {}
	set net::quality {}
	
	#Set up for analysis - set preamps to high scale
	set vertical::verticalIndexA 6
	set net::chAScale "25V Max"
	vertical::adjustVertical .scope.verticalA A same

	set vertical::verticalIndexB 6
	set net::chBScale "25V Max"
	vertical::adjustVertical .scope.verticalB B same
	
	#Make sure we're using a sine wave for analysis
	sendCommand "WW0"
	
	#Set the output of the waveform generator
	#set wave::amplitude $net::maxAmplitude
	#wave::adjustAmplitude $wave::amplitude
	[wave::getWavePath].amp.ampSlider set $net::maxAmplitude
	update
	wave::adjustAmplitude [[wave::getWavePath].amp.ampSlider get]
	update
	
	#Set up the frequency list
	set net::testFrequencies {}
	set net::xValues {}
	set temp $net::startFrequency
	
	if {$net::frequencyStepMode == "log"} {
	
		#Determine which decade the start frequency is in
		set startDecade [net::axisStartDecade]
		
		#Determine which decade the end frequency is in
		set endDecade [expr {floor(log10($net::endFrequency))}]

		#Determine how many decades we are going to span
		#set decadeSpan [expr {$endDecade-$startDecade+1}]
		#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
		set decadeSpan [net::axisDecadeSpan]
		puts "$startDecade $endDecade $decadeSpan"
		
		set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
		
		if {$net::stepChoice == "decade"} {
			#Evenly spaced in Hz inside each decade
			set net::testFrequencies [net::decadeFrequencies $net::startFrequency $net::endFrequency $net::frequencyDecadePoints]
		} else {
			#Multiply by the logarithmic step
			while {$temp <= $net::endFrequency} {
				lappend net::testFrequencies $temp
				set temp [expr {$temp*$net::frequencyLogStep}]
			}
		}
		foreach temp $net::testFrequencies {
			#Calculate the corresponding x location for this frequency
			set currentX [expr {$::net::leftBorder+log($temp/(pow(10,[net::axisStartDecade])))/log(10)*$decadeWidth}]
			lappend net::xValues [expr {round($currentX)}]
		}
	} else {
		#Linear Step Mode

		#A small step over a wide range built millions of points at once (the window froze, and the
		#sweep would take weeks): refuse more than maxSweepPoints
		set nrPoints [expr {floor(($net::endFrequency-$net::startFrequency)/double($net::frequencyLinStep)) + 1}]
		if {$nrPoints > $net::maxSweepPoints} {
			tk_messageBox		\
				-title "Sweep Settings"	\
				-icon warning	\
				-type ok	\
				-message "This linear step gives [format %.0f $nrPoints] points (at most $net::maxSweepPoints are allowed).\nPlease choose a larger frequency step or a smaller range."
			set net::analyzeEnable 0
			set net::status "Idle"
			return
		}

		#Populate the X-Coordinate and Test Frequency Lists
		for {set i $net::startFrequency} {$i <= $net::endFrequency} {set i [expr {$i+$net::frequencyLinStep}]} {
			#Store the frequency value
			lappend net::testFrequencies $i
			#Calculate the corresponding x-coordinate for this frequency
			set currentX [expr {$net::leftBorder+($i-$net::startFrequency)/double($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
			lappend net::xValues $currentX
		}
	}

	#Start the analysis
	set testFrequencyIndex 0
	set currentFrequency [lindex $testFrequencies $testFrequencyIndex]
	puts "========================================================"
	puts "Start testing at $currentFrequency Hz"
	
	#Captures requested before the sweep (scope mode, trigger/timebase changes) may still be on
	#their way.  Wait for them until nothing has been sent or received for one capture time +
	#0.3 s: the device does not answer every request (a new request replaces a capture in progress),
	#so the count is often too high, and then it is reset.  (It used to wait one capture time + 1 s
	#from here, which delayed most sweeps by a second: entering the analyzer already ends any capture
	#with a manual trigger, so the port is usually quiet by the time START is pressed.)
	#Otherwise the first point waits for its full timeout before it is measured again.
	#This relies on no request being left waiting for a trigger: entering the analyzer cancels the
	#scope's scheduled requests before its manual trigger, which ends the ones already sent.
	#The wait is at most one quiet period, also if the PC clock is set back meanwhile, and STOP
	#ends it (net::stopSweep writes the variable).
	if {$scope::pendingCaptures > 0} {
		set quiet [expr {round(1000.0*$scope::sampleDepth*[timebase::getSamplingPeriod]) + 300}]
		set since [expr {[clock milliseconds] - max($scope::lastRequest, $scope::lastCapture)}]
		if {($since >= $quiet) || ($since < 0)} {
			set scope::pendingCaptures 0
		} else {
			set drainTimer [after [expr {$quiet - $since}] {set scope::pendingCaptures 0}]
			while {($scope::pendingCaptures > 0) && [net::sweepIsCurrent $gen]} {vwait scope::pendingCaptures}
			after cancel $drainTimer
		}
	}

	#Analyze this frequency point (unless STOP or START ran during the update calls above)
	set net::numIterations 0
	if {![net::sweepIsCurrent $gen]} {return}
	net::analyzeFrequency $currentFrequency
	
	#Everything else is taken care of by the data event handler
	
}

#This process starts the hardware analyzing the currentFrequency point
proc net::analyzeFrequency { freq } {
	variable captureOK
	variable numIterations
	variable netTimeout
	variable numIterations

	#After every update below, stop if this sweep was stopped or replaced meanwhile, before
	#anything else is sent to the device (see net::sweepIsCurrent)
	set gen $net::sweepGeneration

	#Update the display
	set net::currentFrequencyDisplay [cursor::formatFrequency $freq 1]
	
	#Set the output frequency of the generator
	wave::sendFrequency $freq

	#Set the sample rate to match the output frequency (only sent when it changes)
	net::adjustSampleRate $freq

	#Enable AC coupling for both channels (once per sweep: nothing changes it during the sweep)
	if {!$net::sweepCouplingSet} {
		set vertical::couplingA AC
		vertical::updateCoupling .scope.verticalA A
		set vertical::couplingB AC
		vertical::updateCoupling .scope.verticalB B
		set net::sweepCouplingSet 1
	}

	#Set the trigger level to 0V, we always trigger off channel A
	#The trigger level has to be updated on each pass because the hardware offset
	#values are specific to the range setting of the preamp and this range can change
	#during the recursion.
	set cursor::trigPos [expr {($display::yAxisEnd-$display::yAxisStart)/2.0+$display::yAxisStart}]
	set trigger::triggerVoltage 0.0
	trigger::updateTriggerLevel
	#One update for the whole setup (there were four, each redrawing the window): keeps the window
	#responsive; STOP or START pressed meanwhile end this point here
	update
	if {![net::sweepIsCurrent $gen]} {return}

	#Acquire the waveform
	net::dbg "===================== REQUESTING FREQUENCY POINT at $freq ========================"
	# debug1 output 
	set net::debugField1 [expr {round($freq*100)/100.0}] 
	
	#processFreqPoint only accepts a capture while this is set
	set net::capturePending 1
	set net::ignoredCapture 0
	scope::acquireWaveform
	#On timeout run the handler ourselves, otherwise a lost capture leaves the sweep stuck on "Analyzing".
	#Cancel any earlier timer first: the update calls above can run a nested processFreqPoint that starts
	#its own timer, and losing track of it makes it fire later in the middle of a healthy sweep.
	#Allow three extra signal periods so very low frequencies are not cut off.
	after cancel $netTimeout
	set timeoutMs [expr {12000 + round(3000.0/$freq)}]
	set netTimeout [after $timeoutMs [list net::captureTimeout $gen]]
	update
}

# net::captureTimeout
#
# No capture arrived for the current point in time.  If a reply was ignored meanwhile, the count of
# outstanding requests (scope::pendingCaptures) was out of step with the device - an earlier request
# was never answered - so our reply was taken for an older one: resynchronise and measure the point
# again once, silently.  Otherwise the capture really is missing: report it as before.
proc net::captureTimeout {gen} {
	set scope::pendingCaptures 0
	if {$net::ignoredCapture && [net::sweepIsCurrent $gen]} {
		puts "NET:   capture count out of step, measuring the point again"
		set net::ignoredCapture 0
		set net::capturePending 0
		net::continueSweep $gen
		return
	}
	set scope::scopeData -1
	net::processFreqPoint
}

#This process is called after new data is received from the hardware
proc net::processFreqPoint {} {
	variable netTimeout
	variable currentFrequency
	variable testFrequencies
	variable testFrequencyIndex
	variable numIterations
	
	#Only the capture requested by analyzeFrequency belongs to the current point.  Any other
	#capture (one started outside the sweep) would be booked to the wrong frequency and start a
	#second capture chain, so ignore it.  The timeout handler also arrives here while pending.
	if {!$net::capturePending} {
		puts "NET:   ignoring a capture the sweep did not request"
		return
	}
	set net::capturePending 0

	#The sweep this capture belongs to; the retries and the step to the next point below only
	#continue while it is still the current, running sweep (see net::sweepIsCurrent)
	set gen $net::sweepGeneration

	net::dbg "..................... PROCESSING FREQUENCY POINT at $currentFrequency ........................"
	set net::debugField2 [expr {round($currentFrequency*100)/100.0}] 

	#Check to see if the acquisition was successful
	if {$scope::scopeData == -1} {
		if {!$net::analyzeEnable} {return}
		tk_messageBox		\
			-title "Analyzer Error"	\
			-message "Input signal was not detected.\nPlease ensure that the waveform generator and channel A of\nthe oscilloscope are connected to the input of the circuit under test.\nConnect channel B to the output of your circuit."	\
			-type ok	\
			-icon warning
		set net::analyzeEnable 0
	} else {
		after cancel $netTimeout
	}
	
	#Check to make sure that the net analyzer is still enabled
	if {$net::analyzeEnable} {
		#net::updateScopeDisplay
	} else {
		return
	}
	
	#See if we're in an infinite loop
	incr numIterations
	if {$numIterations > 50} {
		tk_messageBox		\
			-title "Analysis Failure"	\
			-message "Analysis Failed."	\
			-type ok	\
			-icon warning
		set net::analyzeEnable 0
		return
	}
	
	#Get samples from scope
	set dataA [lindex $scope::scopeData 0]
	set dataB [lindex $scope::scopeData 1]
	
	#Calculate Channel A Min/Max
	set temp [net::findMinMax $dataA]
	set minimum [lindex $temp 0]
	set maximum [lindex $temp 1]
	set average [net::calculateAverage $dataA]
	set sigAmplitudeA [expr {$maximum - $minimum}]
	net::dbg "NET:   A: min $minimum max $maximum average $average sigAmp $sigAmplitudeA"
	
	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set minAmplitude 106
		set minAverage 852
		set maxAverage 1196
		set maxAmplitude 2000
		set floorAmplitude 56
	} else {
		set minAmplitude 53
		set minAverage 426
		set maxAverage 598
		set maxAmplitude 1000
		set floorAmplitude 28
	}
	
	#Check to see if we need to change the preamp on channel A
	if {$sigAmplitudeA < $minAmplitude && ($vertical::verticalIndexA == 6)&&($average > $minAverage && $average < $maxAverage)} {
		set vertical::verticalIndexA 3
		set net::chAScale "2.5V Max"
		vertical::adjustVertical .scope.verticalA A same
		update
		net::dbg "    !!!!! Adjusting Channel A preamp to 2.5V scale. !!!!! and reacquiring data"
		#Do another analysis at this frequency
		net::continueSweep $gen
		return
	} 
	if {($maximum > $maxAmplitude || $minimum < $floorAmplitude) && ($vertical::verticalIndexA == 3) } {
		set vertical::verticalIndexA 6
		set net::chAScale "25V Max"
		vertical::adjustVertical .scope.verticalA A same
		update
		net::dbg "    !!!!! Adjusting Channel A preamp to 25V scale. !!!!! and reacquiring data"
		#Do another analysis at this frequency
		net::continueSweep $gen
		return
	} elseif {$maximum > $maxAmplitude} {
		#Channel A is over range on its least sensitive (25 V) range.  Measuring again with the same
		#settings fails the same way (50 times, then "Analysis Failed"), so lower the generator
		#amplitude first, as for channel B below
		if {$wave::amplitude <= 1} {
			tk_messageBox	\
				-title "Analyzer Error"	\
				-icon warning	\
				-type ok	\
				-message "The signal on channel A is too large, even at the lowest generator amplitude.\nCheck the connections: channel A should measure the generator output (the input of the circuit)."
			set net::analyzeEnable 0
			return
		}
		set temp [expr {min($wave::amplitude-1, round($wave::amplitude*0.7))}]
		if {$temp < 1} {set temp 1}
		[wave::getWavePath].amp.ampSlider set $temp
		wave::adjustAmplitude $temp
		net::dbg "    !!!!! Channel A over range on the 25V scale, decreasing waveform output amplitude to $temp% and reacquiring data"
		#Do another analysis at this frequency
		net::continueSweep $gen
		return
	}
	
	#Calculate Channel B Min/Max
	set temp [net::findMinMax $dataB]
	set minimum [lindex $temp 0]
	set maximum [lindex $temp 1]
	set average [net::calculateAverage $dataB]
	set sigAmplitudeB [expr {$maximum-$minimum}]
	net::dbg "NET:   B: min $minimum max $maximum average $average sigAmp $sigAmplitudeB"
	
	net::dbg "NET:   sigAmplitudeB $sigAmplitudeB average $average index $vertical::verticalIndexB"
	
	#Check to see if we need to change the preamp on channel B
	if {($sigAmplitudeB < $minAmplitude) && ($vertical::verticalIndexB == 6)&&($average > $minAverage) && ($average < $maxAverage)} {
		set vertical::verticalIndexB 3
		set net::chBScale "2.5V Max"
		vertical::adjustVertical .scope.verticalB B same
		net::dbg "    !!!!! Adjusting Channel B preamp to 2.5V scale. !!!!! and reacquiring data"
		update
		#Do another analysis at this frequency
		net::continueSweep $gen
		return
	} elseif {$sigAmplitudeB < $minAmplitude && $wave::amplitude < $net::maxAmplitude} {
		#Increase the waveform amplitude: straight to the amplitude that gives about 3x the minimum
		#signal (it went up 10% per capture, so after a resonance peak had lowered it, getting it
		#back took up to dozens of captures at one frequency).  At most 4x per step, as a noisy
		#small signal is not a reliable measure; at least +1%, otherwise small amplitudes never change.
		set temp $wave::amplitude
		set factor [expr {3.0*$minAmplitude/max($sigAmplitudeB, 1)}]
		if {$factor > 4.0} {set factor 4.0}
		set temp [expr {max($temp+1, round($temp*$factor))}]
		if {$temp > $net::maxAmplitude} {set temp [expr {round($net::maxAmplitude)}]}
		if {$temp > 100} {set temp 100}
		[wave::getWavePath].amp.ampSlider set $temp
		#The waveform window is hidden in this mode, so the slider's -command doesn't run: send it here
		wave::adjustAmplitude $temp
		net::dbg "      !!!!! Increasing waveform output amplitude to $temp%"
		#Do another analysis at this frequency
		net::continueSweep $gen
		return
	}
	
	if {($maximum > $maxAmplitude || $minimum < $floorAmplitude) && ($vertical::verticalIndexB == 3)} {
		set vertical::verticalIndexB 6
		set net::chBScale "25V Max"
		vertical::adjustVertical .scope.verticalB B same
		update
		#Do another analysis at this frequency
		net::dbg "      !!!!!! XXXXXXXXXXXXXX  !!!!! and reacquiring data"
		net::continueSweep $gen
		return
	} elseif {($maximum > $maxAmplitude || $minimum < $floorAmplitude)  && $wave::amplitude > 1} {
		#Decrease the waveform amplitude.  The signal is clipped, so its real size is unknown: 30%
		#down per capture (it was 10%, many captures at a resonance peak).  The increase above aims
		#at 3x the minimum signal, well below over range, so the two don't alternate.  Step by at
		#least 1%, otherwise small amplitudes never change.
		set temp $wave::amplitude
		set temp [expr {min($temp-1, round($temp*0.7))}]
		if {$temp < 1} { set temp 1}
		[wave::getWavePath].amp.ampSlider set $temp
		#The waveform window is hidden in this mode, so the slider's -command doesn't run: send it here
		wave::adjustAmplitude $temp
		net::dbg "      !!!!! Decreasing waveform output amplitude to $temp%  !!!!! and reacquiring data"
		#Do another analysis at this frequency
		net::continueSweep $gen
		return
	}
	
	#See if we need to flag this reading as questionable
	if {$sigAmplitudeB < 10} {
		set captureOK 2
	} else {
		set captureOK 1
	}
	
	#Measure the actual output frequency
	set mFreq [net::measureFrequency]

	# IS addition, delete and visualize a few extra debug values (frequency, period and so on) 
	# on the scope screen inside the network analyzer window
	.net.scope.display delete scopeFreqLabel
	.net.scope.display delete scopeTimeLabel
	.net.scope.display delete scopePeriodLabel
	.net.scope.display create text 	\
		10 15	\
		-text "F (set): [cursor::formatFrequency $currentFrequency 1]"	\
		-font {-size -12 -weight normal}	\
		-fill "white smoke"	\
		-anchor "w" \
		-tag scopeFreqLabel
	.net.scope.display create text 	\
		155 15	\
		-text "(est): [cursor::formatFrequency $mFreq 1]"	\
		-font {-size -12 -weight normal}	\
		-fill "white smoke"	\
		-anchor "w" \
		-tag scopeFreqLabel
	.net.scope.display create text 	\
		10 30	\
		-text "T (set): [timebase::formatTime3 [expr {1.0/$currentFrequency}]]"	\
		-font {-size -12 -weight normal}	\
		-fill "white smoke"	\
		-anchor "w" \
		-tag scopePeriodLabel
	.net.scope.display create text 	\
		155 30	\
		-text "(est): [timebase::formatTime3 [expr {1.0/$mFreq}]]"	\
		-font {-size -12 -weight normal}	\
		-fill "white smoke"	\
		-anchor "w" \
		-tag scopePeriodLabel

	#Get the current timebase setting
	set setting [lindex [lindex $timebase::validTimebases $timebase::newTimebaseIndex] 0]
	set timebaseString "[timebase::formatTime $setting]"
	.net.scope.display create text 	\
		10 45	\
		-text "Sample Rate: $timebaseString"	\
		-font {-size -12 -weight normal}	\
		-fill "white smoke"	\
		-anchor "w" \
		-tag scopeTimeLabel

	set freq [lindex $testFrequencies $testFrequencyIndex]

	# IS addition, possibility to use either measured or exact frequency for plotting the gain and phase
	#The measured frequency is only trusted when it is close to the set one (normally it is within
	#about 2%).  A noisy or small channel A signal gives extra zero crossings and so 2-3x the real
	#frequency; lock-in references built at that frequency give a meaningless magnitude and phase.
	#Then use the set frequency and flag the point as questionable.
	if {$mFreq > 0 && $net::useEstimatedFrequency == 1 && abs($mFreq/$currentFrequency - 1.0) <= 0.10} {
		set freq $mFreq
	} elseif {$mFreq > 0 && $net::useEstimatedFrequency == 1} {
		puts "NET:   measured frequency $mFreq Hz is far from the set $currentFrequency Hz, using the set frequency and flagging the point"
		set freq [lindex $testFrequencies $testFrequencyIndex]
		set captureOK 2
	} else {
		set freq [lindex $testFrequencies $testFrequencyIndex]
	}
	
	net::dbg "NET:   Test Freq. $currentFrequency Actual Freq.: $mFreq Using: $freq"

	# IS addition, show the number of periods that completely fit the whole time interval during the acqusition
	# flag in red if we acuired less than 4 periods just to knwo that the measurements will be done not so accurately. 
	.net.scope.display delete scopeNrPeriods
	set nrFittedPeriods [net::calculateNumberOfFittedPeriods $dataA $freq]
	set nrFittedColor "white smoke"
	if {$nrFittedPeriods < 4} {set nrFittedColor "red"}
	.net.scope.display create text 	\
		10 60	\
		-text "# Full Periods: $nrFittedPeriods"	\
		-font {-size -12 -weight normal}	\
		-fill $nrFittedColor	\
		-anchor "w" \
		-tag scopeNrPeriods

	#Create the reference sine wave for this frequency
	net::createSineRef $freq

	#Create the reference cosine wave for this frequency
	net::createCosRef $freq
	
	#Retrieve data from scope and convert it
	#Without the scope's Invert option (its menu stays on in the analyzer): an inverted channel
	#turned the measured phase by 180 degrees
	set dataARaw $dataA
	set dataA [vertical::snapshotVoltages $dataARaw [lreplace [vertical::conversionSnapshot A] 3 3 0]]
	set dataBRaw $dataB
	set dataB [vertical::snapshotVoltages $dataBRaw [lreplace [vertical::conversionSnapshot B] 3 3 0]]
	
	# IS addition, debug code which should be ignored and did not really worked
	# phase calculation from the picoscope forum without reference signals
	# acos(integral(A*B)/(sqrt(integral(A*A))*sqrt(integral(B*B))))/Pi*180
	# set pico_AA [net::multiplyWaveforms $dataA $dataA]
	# set pico_int_AA [net::integrateWaveform $pico_AA]
	# set pico_BB [net::multiplyWaveforms $dataB $dataB]
	# set pico_int_BB [net::integrateWaveform $pico_BB]
	# set pico_AB [net::multiplyWaveforms $dataA $dataB]
	# set pico_int_AB [net::integrateWaveform $pico_AB]
	# set pico_rad [expr {acos($pico_int_AB / sqrt($pico_int_AA * $pico_int_BB))}]
	# set pico_deg [expr {$pico_rad/$net::pi*180.0}]
	# puts "############ Frequency: $freq PICO-phase: $pico_deg"
	

	# IS addition, computes the indexes (beginning and end) for the 1024 dataA sequence, whhere
	# the interval [index0, index1] exactly captures even number of periods. The point 512 is the center
	# where the triggering should have happened. 
	set indexes [net::calculateBeginningEndIndexes $dataA $freq]

	set lineColor "gold"
	#sometimes there is a problem with estimation of crossings in A channel and then index0 and index1 are the same 
	# which leads to zero amplitude for A and impossibility to estimate Gain in dB
	# set net::debugField1 [lindex $indexes 0]
	# set net::debugField2 [lindex $indexes 1]

	set useFit 0
	if {[lindex $indexes 0] == [lindex $indexes 1]} {
		set indexes {}
		lappend indexes 0
		lappend indexes 1023
		#Fewer than 2 whole periods in the capture (1 Hz and below on the CGM-101, whose slowest
		#sample rate gives a 2 s capture).  The lock-in below needs whole periods, so fit a sine of
		#the known frequency to the whole capture instead (least squares): that is exact for any
		#part of a period, and the same as the lock-in for whole periods.  These points used to be
		#flagged as bad although the capture was fine.  Below about 0.8 period the fit can't tell
		#the sine from the offset well any more: flag those.
		set useFit 1
		set lineColor "orange"
		set periods [expr {1023.0/[timebase::getSamplingRate]*$freq}]
		if {$periods < 0.8} {
			puts "NET:   only [format %.2f $periods] period captured at $currentFrequency Hz, point flagged"
			set captureOK 2
			set lineColor "red"
		} else {
			net::dbg "NET:   [format %.2f $periods] periods captured, using a sine fit"
		}
	}
	
	if {[lindex $indexes 1] > 1023} {
		set temp [lindex $indexes 0]
		set indexes {}
		lappend indexes $temp
		lappend indexes 1023
		set lineColor "red"
		#puts "Indexes: [lindex $indexes 0] [lindex $indexes 1]"
	}

	# IS, addition, draw the vertical lined which correspond to the index0 and index1 
	.net.scope.display delete indexLines1
	.net.scope.display delete indexLines2
	.net.scope.display delete indexLines3
	.net.scope.display create line	\
		[expr {[lindex $indexes 0] / 1024.0 * $net::scopePlotWidth}] 0 [expr {[lindex $indexes 0] /1024.0 * $net::scopePlotWidth}] $net::scopePlotWidth	\
		-tag indexLines1	\
		-fill $lineColor
	.net.scope.display create line	\
		[expr {[lindex $indexes 1] / 1024.0 * $net::scopePlotWidth}] 0 [expr {[lindex $indexes 1] /1024.0 * $net::scopePlotWidth}] $net::scopePlotWidth	\
		-tag indexLines2	\
		-fill $lineColor
	.net.scope.display create line	\
		[expr {$net::scopePlotWidth / 2}] 0 [expr {$net::scopePlotWidth / 2}] $net::scopePlotWidth	\
		-tag indexLines3	\
		-fill $lineColor



	# IS addition, debug code which should be ignored 
	# puts "[lindex $net::sineRef 511] [lindex $net::sineRef 512] [lindex $net::sineRef 513] "
	# puts "[lindex $net::sineRef [expr {[lindex $indexes 0] - 1}]] [lindex $net::sineRef [expr {[lindex $indexes 0]}]] [lindex $net::sineRef [expr {1 + [lindex $indexes 0]}]]"
	# puts "[lindex $net::sineRef [expr {[lindex $indexes 1] - 1}]] [lindex $net::sineRef [expr {[lindex $indexes 1]}]] [lindex $net::sineRef [expr {1 + [lindex $indexes 1]}]]"
	# puts "[lindex $net::cosRef 511] [lindex $net::cosRef 512] [lindex $net::cosRef 513] "

	if {$useFit} {
		lassign [net::sineFit $dataA] iPhaseA qPhaseA
	} else {
		set eii [net::multiplyWaveformsAccurately $dataA $net::sineRef $indexes]
		set iPhaseA [net::integrateWaveformExactPeriodBoundaries $eii $indexes]

		set eiq [net::multiplyWaveformsAccurately $dataA $net::cosRef $indexes]
		set qPhaseA [net::integrateWaveformExactPeriodBoundaries $eiq $indexes]
	}

	#Calculate magnitude
	set magA [expr {(2.0)*sqrt(pow($iPhaseA,2)+pow($qPhaseA,2))}]

	net::dbg "NET:   Frequency: $freq"
	net::dbg "NET:   Channel A"
	net::dbg "NET:       iPhase $iPhaseA"
	net::dbg "NET:       qPhase $qPhaseA"
	net::dbg "NET:       mag $magA"

	#Calculate phase
	set radA [expr {atan2($qPhaseA,$iPhaseA)}]
	set degA [expr {$radA/$net::pi*180.0}]

	#Components for Channel B
	if {$useFit} {
		lassign [net::sineFit $dataB] iPhaseB qPhaseB
	} else {
		set eii [net::multiplyWaveformsAccurately $dataB $net::sineRef $indexes]
		set iPhaseB [net::integrateWaveformExactPeriodBoundaries $eii $indexes]

		set eiq [net::multiplyWaveformsAccurately $dataB $net::cosRef $indexes]
		set qPhaseB [net::integrateWaveformExactPeriodBoundaries $eiq $indexes]
	}

	#Calculate magnitude
	set magB [expr {(2.0)*sqrt(pow($iPhaseB,2)+pow($qPhaseB,2))}]
	
	#Calculate phase
	set radB [expr {atan2($qPhaseB,$iPhaseB)}]
	set degB [expr {$radB/$net::pi*180.0}]
	#set degB $pico_deg

	net::dbg "NET:   Channel B"
	net::dbg "NET:       iPhase $iPhaseB"
	net::dbg "NET:       qPhase $qPhaseB"
	net::dbg "NET:       mag $magB"


	# IS addition, computation of Gain/Mag using simple ration of amplitudes, 
	# in the end not a very accurate method for high frequencies with low amplitudes
	# because the amplitude in channel B is overestimated and the plot goes a bit up
	# compare to the other methods. For low frequency and strong signals, the 
	# results are the same as with other mthods.
	# set minA [net::findMinOneChannel $dataA]
	# set maxA [net::findMaxOneChannel $dataA]
	# set minB [net::findMinOneChannel $dataB]
	# set maxB [net::findMaxOneChannel $dataB]
	# set magA [expr {$maxA - $minA}]
	# set magB [expr {$maxB - $minB}]


	#IS addition, another way of computing things, using the FFT and Flat Top windowing.
	# the results are exactly the same as with the above discrete Fourrier transform
	# set ampPhaseA [net::getAmplutudeUsingFFT $dataA]
	# set ampPhaseB [net::getAmplutudeUsingFFT $dataB]
	# set magA [lindex $ampPhaseA 0]
	# set magB [lindex $ampPhaseB 0]
	# set degA [lindex $ampPhaseA 1]
	# set degB [lindex $ampPhaseB 1]


	#Calculate the overall phase response, without the delay of channel B behind channel A
	set delay [net::channelDelay]
	set phase [expr {$degB-$degA+360.0*$freq*$delay}]
	net::dbg "NET:   B-A [format %.3f [expr {$degB-$degA}]] deg, channel delay [format %.0f [expr {$delay*1E9}]] ns corrected"
	#Into the phase axis' range by whole turns (one turn wasn't always enough with the correction)
	set phase [net::wrapPhase $phase]

	#A zero magnitude would give log(0) = -Inf (hangs the axis scaling) or 0/0 (stalls the sweep),
	#so record a floor value and flag the point as questionable instead
	if {($magA <= 0) || ($magB <= 0)} {
		puts "ERROR: zero magnitude (magA = $magA, magB = $magB), point flagged as bad"
		set ratio -100.0
		set captureOK 2
	} else {
		set ratio [expr {20.0*log($magB/$magA)/log(10)}]
	}

	# IS addition, debug which can be ignored, plots how many periods are analyzed for each frequency value
	# set ratio [net::calculateNumberOfFittedPeriods $dataA]
	
	#Record the magnitude and phase values (never into a sweep that replaced this one)
	if {$gen != $net::sweepGeneration} {return}
	lappend net::xFreq $currentFrequency
	lappend net::yMag $ratio
	lappend net::yPhase $phase
	lappend net::quality $captureOK
		

	# IS addition, debug code that shows that someting the testFrequencies array can be smaller 
	# than the actual xFreq becasue the usb requests are asynchronous and 
	# there can be double insertion of analyzed frequencies into the xFreq array

	set currenntIndex [llength $net::xFreq]
	set currenntIndex [expr {$currenntIndex - 1}]
	if {[lindex $net::testFrequencies $currenntIndex] != $currentFrequency} {
		tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency missmatch between requested and processed."	\
			-type ok			\
			-icon warning
		set net::analyzeEnable 0
	}


	# puts "Debug: [llength $net::xValues] [llength $net::testFrequencies] [llength $net::xFreq] [llength $net::yMag]" 
	# set temp_last_f [expr {[llength $net::testFrequencies] -1}] 
	# set temp_last_xF [expr {[llength $net::xFreq] -1}] 
	# puts "[lindex $net::testFrequencies 0] [lindex $net::xFreq 0] [lindex $net::testFrequencies $temp_last_f] [lindex $net::xFreq $temp_last_xF]"
	# set temp_last_f [expr {[llength $net::testFrequencies] -2}] 
	# set temp_last_xF [expr {[llength $net::xFreq] -2}] 
	# puts "[lindex $net::testFrequencies 0] [lindex $net::xFreq 0] [lindex $net::testFrequencies $temp_last_f] [lindex $net::xFreq $temp_last_xF]"

	
	if {$net::debugEnable} {
		set answer [tk_messageBox	\
			-type yesnocancel	\
			-message "Dump analysis point to CSV?"	\
			-default no]
		
		if {$answer == "cancel"} {
			set net::analyzeEnable 0
		} elseif {$answer == "yes"} {
			set fileId [open "NetDebug.csv" w]
			puts $fileId "Frequency,$freq"
			puts $fileId "Channel A"
			puts $fileId "iPhase,qPhase,mag"
			puts $fileId "$iPhaseA,$qPhaseA,$magA"
			puts $fileId "Channel B"
			puts $fileId "iPhase,qPhase,mag"
			puts $fileId "$iPhaseB,$qPhaseB,$magB"
			
			puts $fileId "Data A, DataB,Sine Ref,Cos Ref"
			foreach sampleA $dataA sampleB $dataB sampleSin $net::sineRef sampleCos $net::cosRef {
				puts $fileId "$sampleA,$sampleB,$sampleSin,$sampleCos"
			}
			close $fileId
			puts "Data written"
		}
	}
	
	#Check to see if the user cancelled the analysis
	if {!$net::analyzeEnable} {
		set net::status "Idle"
		return
	} else {
		net::updateScopeDisplay
		#updateScopeDisplay calls update: the sweep may have been stopped or restarted meanwhile
		if {![net::sweepIsCurrent $gen]} {return}
		#Start analysis of the next point
		incr testFrequencyIndex
		if {$testFrequencyIndex < [llength $testFrequencies]} {
			set currentFrequency [lindex $testFrequencies $testFrequencyIndex]
			set numIterations 0
			net::analyzeFrequency $currentFrequency
		} else {
			set net::status "Idle"
			set net::analyzeEnable 0
		}
	}
	
	#Dynamically update the display
	net::plotRefMag
	net::plotMag 
	net::plotRefPhase
	net::plotPhase
	net::redrawminusNdB
}

proc net::adjustSampleRate {freq} {

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		#1 MS/s is the fastest usable rate, also above 200 kHz on the CGM-101: its 2 MS/s code (B0)
		#samples unevenly, at about 1.94 MS/s before the trigger point and 1.86 MS/s after it
		if {$freq >= 5000} {
			#used to be 4030
			#Sample rate = 1 MHz
			#Sample time = 1024/1000000 = 1024 us
			#Maximum frequency = 1.95313 kHz+
			set sampleRate 1
			#was 1
		} elseif {$freq >= 3000} { 
			#was 2030
			#Sample rate = 500 kHz
			#Sample time = 1024/500000 = 2.048 ms
			#Maximum frequency = 488.28Hz
			set sampleRate 2
			#was 2
		} elseif {$freq >= 1200} {
			#was 1040
			#Sample rate = 250 kHz
			#Sample time = 1024/250000 = 4.096 ms
			#Maximum frequency = 244.14Hz
			set sampleRate 3
			#was 3
		} elseif {$freq >= 508} {
			#Sample rate = 125 kHz
			#Sample time = 1024/125000 = 8.192 ms
			#Maximum frequency = 122.07Hz
			set sampleRate 5
			#was 4
		} elseif { $freq >= 414} {
			#Sample rate = 62.5 kHz
			#Sample time = 1024/62500 = 16.384 ms
			#Maximum frequency = 61.035Hz
			set sampleRate 5
			#was 5
		} elseif {$freq >= 250} {
			#was 204
			#Sample rate = 51.2 kHz
			#Sample time = 1024/51200 = 20 ms
			#Maximum frequency = 50.0Hz
			set sampleRate 6
			#was 6
		} elseif {$freq >= 150} {
			#was 101.2
			#Sample rate = 25.6 kHz
			#Sample time = 1024/25600 = 40 ms
			#Maximum frequency = 25.0Hz
			set sampleRate 7
			#was 7
		} elseif {$freq >=50.6} {
			#Sample rate = 10.24 kHz
			#Sample time = 1024/10240 = 100 ms
			#Maximum frequency = 10.0Hz
			set sampleRate 8
			#was 8
		} elseif {$freq >=25} {
			# was 10.4
			#Sample rate = 5.12 kHz
			#Sample time = 1024/5120 = 200 ms
			#Maximum frequency = 5.0Hz
			set sampleRate 9
		} elseif {$freq >=9} {
			# was 5.2
			#Sample rate = 2.56 kHz
			#Sample time = 1024/2560 = 400 ms
			#Maximum frequency = 2.5Hz
			set sampleRate A
		} elseif {$freq >= 4.2} {
			#was 2.1
			#Sample rate = 1024 Hz
			#Sample time = 1024/1024 = 1 second
			#Maximum frequency = 1.0Hz
			set sampleRate B
		} else {
			#Sample rate = 512Hz
			#Sample time = 1024/512 = 2 seconds
			#Maximum frequency = 1/2 = 0.5Hz
			set sampleRate C
		}
	} else {
		if {$freq >= 65536} {
			#Sample rate = 40 MHz
			#Sample time = 4096/40000000 = 102.4 us
			#Maximum frequency = 9.765 kHz
			#Capture 8 cycles, minimum 8*9.765Hz = 78.12 kHz
			set sampleRate 0
		} elseif {$freq >= 32768} {
			#Sample rate = 20 MHz
			#Sample time = 4096/20000000 = 204.8 us
			#Maximum frequency = 4.88 kHz
			#Capture 8 cycles, minimum 8*4.88Hz = 390625 kHz
			set sampleRate 1
		} elseif {$freq >= 16384} {
			#Sample rate = 10 MHz
			#Sample time = 4096/10000000 = 409.6 us
			#Maximum frequency = 2.44 kHz
			#Capture 8 cycles, minimum 8*2.44kHz = 19.53 kHz
			set sampleRate 2
		} elseif {$freq >= 8192} {
			#Sample rate = 5 MHz
			#Sample time = 4096/5000000 = 819.2 us
			#Maximum frequency = 1.22 kHz
			#Capture 8 cycles, minimum 8*1.22kHz = 9.76 kHz
			set sampleRate 3
		} elseif {$freq >= 4096} {
			#Sample rate = 2.5 MHz
			#Sample time = 4096/2500000 = 1.6 us
			#Maximum frequency = 610 Hz
			#Capture 8 cycles, minimum 8*305 = 4.88 kHz
			set sampleRate 4
		} elseif {$freq >= 2048} {
			#Sample rate = 1.25 MHz
			#Sample time = 4096/1250000 = 3.2768 us
			#Maximum frequency = 305 Hz
			#Capture 8 cycles, minimum 8*305 = 2.44 kHz
			set sampleRate 5
		} elseif {$freq >= 1024} {
			#Sample rate = 625 kHz
			#Sample time = 4096/625000 = 6.6 ms
			#Maximum frequency = 152 Hz
			#Capture 8 cycles, minimum 8*152 = 1.22 kHz
			set sampleRate 6
		} elseif {$freq >= 512} {
			#Sample rate = 312.5 kHz
			#Sample time = 4096/312500 = 13.1 ms
			#Maximum frequency = 76 Hz
			#Capture 8 cycles, minimum 8*76 = 608 Hz
			set sampleRate 7
		} elseif {$freq >= 256} {
			#Sample rate = 156.25 kHz
			#Sample time = 4096/156250 = 26.2 ms
			#Maximum frequency = 38 Hz
			#Capture 8 cycles, minimum 8*38 = 304 Hz
			set sampleRate 8
		} elseif { $freq >= 128} {
			#Sample rate = 78.125 kHz
			#Sample time = 4096/78125 = 52 ms
			#Maximum frequency = 19 Hz
			#Caputre 8 cycles, minimum 8*19 = 152 Hz
			set sampleRate 9
		} elseif {$freq >= 64} {
			#Sample rate = 39.0625 kHz
			#Sample time = 4096/39062.5 = 103 ms
			#Maximum frequency = 9.6Hz
			#Capture 8 cycles, minimum 8*9.6 = 76 Hz
			set sampleRate A
		} elseif {$freq >= 32} {
			#Sample rate = 19.531 kHz
			#Sample time = 4096/19531 = 209 ms
			#Maximum frequency = 4.7Hz
			#Capture 8 cycles, minimum 8*4.7 = 37.6 Hz
			set sampleRate B
		} elseif {$freq >= 16} {
			#Sample rate = 9.765 kHz
			#Sample time = 4096/9765 = 419 ms
			#Maximum frequency = 2.3Hz
			#Capture 8 cycles, minimum 8*2.3 = 18.4Hz
			set sampleRate C
		} elseif {$freq >= 8} {
			#Sample rate = 4.882 kHz
			#Sample time = 4096/4882 = 839 ms
			#Maximum frequency = 1.2Hz
			#Capture 8 cycles, minimum 8*1.2 = 9.6 Hz
			set sampleRate D
		} elseif {$freq >= 4.0} {
			#Sample rate = 2.441 kHz
			#Sample time = 4096/4882 = 1.678 s
			#Maximum frequency = 0.6Hz
			#Capture 8 cycles, minimum 4*0.6 = 4.8 Hz
			set sampleRate E
		} else {
			#Sample rate = 2441 Hz
			#Sample time = 4096/2441 = 1.678 seconds
			#Maximum frequency = 0.6Hz
			set sampleRate F
		}
	}
	
	
	#Find the timebase index that corresponds to the correct sample rate
	set timebaseIndex 0
	foreach timebaseSetting $timebase::validTimebases {
		if {[lindex $timebaseSetting 1] == $sampleRate} {
			#Already set during this sweep: nothing to send.  (Setting it again for every point cost
			#about 25 ms: offsets, auto-trigger count and a display redraw.  A preamp range change
			#sends its own offset.)
			if {$net::sweepRateSet && ($timebase::timebaseIndex == $timebaseIndex) && ($timebase::timebaseMode eq "normal")} {
				return
			}
			set timebase::newTimebaseIndex $timebaseIndex
			timebase::adjustTimebase update
			set net::sweepRateSet 1
			return
		}
		incr timebaseIndex
	}
}

# IS modification, the sine is created starting from the middle point of 1024 samples, so at the point of triggering
proc net::createSineRef {freq} {

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set sampleDepth 1024
	} else {
		set sampleDepth 4096
	}

	set net::sineRef {}
	
	set tStep [expr {1.0/[timebase::getSamplingRate]}]
	
	# for {set i 0} {$i < $sampleDepth} {incr i} {
	# 	set t [expr {$i*$tStep}]
	# 	set temp [expr {sin(2*$net::pi*$freq*$t)}]
	# 	lappend net::sineRef $temp
	# }

	#create sine centered in the middle so at the triggering point.
	set imiddle [expr {$sampleDepth / 2}]
	for {set i 0} {$i < $imiddle} {incr i} {
		set t [expr {($i - $imiddle)*$tStep}]
		set temp [expr {sin(2*$net::pi*$freq*$t)}]
		lappend net::sineRef $temp
	}
	for {set i $imiddle} {$i < $sampleDepth} {incr i} {
		set t [expr {($i - $imiddle)*$tStep}]
		set temp [expr {sin(2*$net::pi*$freq*$t)}]
		lappend net::sineRef $temp
	}

}

# IS modification, the cosine is created starting from the middle point of 1024 samples, so at the point of triggering
proc net::createCosRef {freq} {

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set sampleDepth 1024
	} else {
		set sampleDepth 4096
	}

	set net::cosRef {}
	
	set tStep [expr {1.0/[timebase::getSamplingRate]}]
	
	# for {set i 0} {$i < $sampleDepth} {incr i} {
	# 	set t [expr {$i*$tStep}]
	# 	set temp [expr {cos(2*$net::pi*$freq*$t)}]
	# 	lappend net::cosRef $temp
	# }
	# create cosine centered in the middle so at the triggering point.
	set imiddle [expr {$sampleDepth / 2}]
	for {set i 0} {$i < $imiddle} {incr i} {
		set t [expr {($i - $imiddle)*$tStep}]
		set temp [expr {cos(2*$net::pi*$freq*$t)}]
		lappend net::cosRef $temp
	}
	for {set i $imiddle} {$i < $sampleDepth} {incr i} {
		set t [expr {($i - $imiddle)*$tStep}]
		set temp [expr {cos(2*$net::pi*$freq*$t)}]
		lappend net::cosRef $temp
	}
}

proc net::multiplyWaveforms {waveA waveB} {
	
	set product {}
	
	set averageA [calculateAverage $waveA]
	set averageB [calculateAverage $waveB]
		
	foreach pointA $waveA pointB $waveB {
		lappend product [expr {($pointA-$averageA)*($pointB-$averageB)}]
	}
	
	return $product
}

# IS addition, multiply the waveforms using the specified boundary indexes.
# actually the multiplication can be dome for the whole 1024 range, so it is more for computing the average.
# at the same time, computation of the average is also not really affected by the boundaries, 
# because the triggering happening in the middle, so in the case of Sine, the wave to the left and right 
# from that point is symmetric and does not bias the estimation. In the case of bad triggering, 
# the left and right parts are not symmetric and can shift the average value a bit, but it is very minor, 
# but to be theoretically accurate, the chopping using the indexes is done. 
# net::sineFit
#
# Least-squares fit of a*sin + b*cos + c to a capture (the references net::sineRef / net::cosRef of
# the point's frequency, made by createSineRef / createCosRef).  Works for any part of a period of
# about 0.8 or more.  Returns {a/2 b/2}: the lock-in values (mean of signal*sin and signal*cos over
# whole periods), so magnitude and phase are calculated the same way for both methods.
proc net::sineFit {data} {
	set ss 0.0; set cc 0.0; set sc 0.0; set s1 0.0; set c1 0.0; set n 0
	set xs 0.0; set xc 0.0; set x1 0.0
	foreach x $data s $net::sineRef c $net::cosRef {
		if {($x eq "") || ($s eq "")} {continue}
		set ss [expr {$ss + $s*$s}]
		set cc [expr {$cc + $c*$c}]
		set sc [expr {$sc + $s*$c}]
		set s1 [expr {$s1 + $s}]
		set c1 [expr {$c1 + $c}]
		set xs [expr {$xs + $x*$s}]
		set xc [expr {$xc + $x*$c}]
		set x1 [expr {$x1 + $x}]
		incr n
	}
	#Normal equations, solved with Cramer's rule:
	#  | ss sc s1 | |a|   |xs|
	#  | sc cc c1 | |b| = |xc|
	#  | s1 c1 n  | |c|   |x1|
	set det [expr {$ss*($cc*$n-$c1*$c1) - $sc*($sc*$n-$c1*$s1) + $s1*($sc*$c1-$cc*$s1)}]
	if {abs($det) < 1e-12} {return {0.0 0.0}}
	set detA [expr {$xs*($cc*$n-$c1*$c1) - $sc*($xc*$n-$c1*$x1) + $s1*($xc*$c1-$cc*$x1)}]
	set detB [expr {$ss*($xc*$n-$x1*$c1) - $xs*($sc*$n-$c1*$s1) + $s1*($sc*$x1-$xc*$s1)}]
	return [list [expr {$detA/$det/2.0}] [expr {$detB/$det/2.0}]]
}

proc net::multiplyWaveformsAccurately {waveA waveB indexes} {
	
	set product {}
	
	set averageA [calculateAverageAccurately $waveA $indexes]
	set averageB [calculateAverageAccurately $waveB $indexes]

	foreach pointA $waveA pointB $waveB {
		lappend product [expr {($pointA-$averageA)*($pointB-$averageB)}]
	}
	
	return $product
}

proc net::integrateWaveform {waveform} {
	
	set length [llength $waveform]
	set sum 0
	foreach point $waveform {
		set sum [expr {$sum+$point}]
	}
	return [expr {$sum*1.0/$length}]
}

# IS addition, integration of the signal within the specified indexes [index0 and index1] which 
# improves the accuracy of the gain plot (removes the visual wavyness) and theoretically equaly to 
# proper windowing of the signal with the FFT approach. The original calculation is 
# partially wrong: the average and the value of the integral are oscillating because they are 
# computed for all 1024 samples, not taking into accout the real period of the signal
proc net::integrateWaveformExactPeriodBoundaries {waveform indexes} {
	set length 0
	set sum 0
	for {set i [lindex $indexes 0]} {$i <= [lindex $indexes 1]} {incr i} {
		set sum [expr {$sum + [lindex $waveform $i]}]
		incr length
	}
	return [expr {$sum * 1.0 / $length}]
}

proc net::findMinMax {data} {

	#set average [calculateAverage $data]

	set length [llength $data]
	set length [expr {$length - 1}]
	set maximum 0
	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set minimum 2047
	} else {
		set minimum 1023
	}
	
	for {set i 0} {$i < $length} {incr i} {
		set datum [lindex $data $i]
		#set datum [expr {$datum - $average}]
		if {$datum > $maximum} {
			set maximum $datum
		}
		if {$datum < $minimum} {
			set minimum $datum
		}
	}
	set returnValues {}
	lappend returnValues $minimum
	lappend returnValues $maximum
	return $returnValues
}

proc net::calculateAverage {data} {
	#Determine the number of samples
	set numSamples [llength $data]

	#Determine the average of the samples
	set average 0
	for {set i 0} {$i < $numSamples} {incr i} {
		set average [expr {$average + [lindex $data $i]}]
	}
	set average [expr {$average*1.0/$numSamples}]
	return $average
}

# IS addition, averaging of the signal within the specified indexes [index0 and index1] which 
# improves the accuracy of the gain plot (removes the visual wavyness) and theoretically equaly to 
# proper windowing of the signal with the FFT approach. The original calculation is 
# partially wrong: the average and the value of the integral are oscillating because they are 
# computed for all 1024 samples, not taking into accout the real period of the signal
proc net::calculateAverageAccurately {data indexes} {
	set average 0
	set length 0
	
	for {set i [lindex $indexes 0]} {$i <= [lindex $indexes 1]} {incr i} {
		#puts "[lindex $data $i]   [lindex $indexes 0]    [lindex $indexes 1] "
		set average [expr {$average + [lindex $data $i]}]
		incr length
	}
	set average [expr {$average * 1.0 / $length}]
	return $average
}

# IS addition, computes the indexes (beginngi and end) for the 1024 dataA sequence, whhere
# the interval [index0, index1] exactly captures even number of periods. The point 512 is the center
# where the triggering should have happened. 
proc net::calculateBeginningEndIndexes {data frequency} {
	set numSamples [llength $data]
	
	# the signal iz 0-triggered and 0 is in the middle , 1024/2, but something it is a bit more than the middle 
	set indexes {}

	set sampler_sampling_dt [expr {1.0/[timebase::getSamplingRate]}]
	set seqLengthTime [expr {$sampler_sampling_dt * ($numSamples - 1)}]
	set numberOfAnalyzedPeriods [expr round(floor($seqLengthTime * $frequency))]
	
	# make even number of periods on both sides of the center (trigger ) point
	set numberOfAnalyzedPeriods [expr {$numberOfAnalyzedPeriods - $numberOfAnalyzedPeriods % 2 }]
	
	# recompute the number of samples that cover that 'integer' numberOfPeriods
	set nrSamplesOneWay [expr {($numberOfAnalyzedPeriods / 2.0) / $sampler_sampling_dt / $frequency}]
	
	lappend indexes [expr {round($numSamples / 2 - $nrSamplesOneWay)}] 
	# at this point sine passes thrtough 0
	lappend indexes [expr {round($numSamples / 2 + $nrSamplesOneWay)}] 
	# last point is approximately 0 (sine passing through 0)

	#puts "index: [lindex $indexes 0] [lindex $indexes 1]"

	return $indexes
}

# IS addition, compute the INTEGER number of the periods for the signal which will exactly fit the acqusition time
proc net::calculateNumberOfFittedPeriods {data frequency} {
	set numSamples [llength $data]
	set sampler_sampling_dt [expr {1.0/[timebase::getSamplingRate]}]
	set seqLengthTime [expr {$sampler_sampling_dt * ($numSamples - 1)}]
	set nrPeriods [expr round(floor($seqLengthTime * $frequency))]

	return $nrPeriods
}

proc net::plotMag {} {

	if {![winfo exists .net.graphs.mag]} {return}

	set y $net::yMag

	#xFreq and yMag are appended together, but never read past either list
	set length [expr {min([llength $y], [llength $net::xFreq])}]
	#Remove the old curve first: a sweep that stopped after its first point left the previous
	#sweep's curve on screen with no data behind it
	.net.graphs.mag delete magTag
	if {$length < 2} {
		.net.graphs.mag delete resonantTag
		return
	}

	net::yScale mag
	
	#Determine how many ticks to display
	set ticks [expr {($net::topTick-$net::botTick)/10}]
	set magMajorTick [expr {$net::plotHeight/$ticks}]
	
	for {set index 1} {$index < $length} {incr index} {
	
		#Position from the measured frequency on the current axis; the stored xValues list
		#can be rebuilt with a different length or scale while points are still arriving
		set x1 [net::convertFrequencyToCoordinate [lindex $net::xFreq [expr {$index-1}]]]
		set x2 [net::convertFrequencyToCoordinate [lindex $net::xFreq $index]]
		set y1 [lindex $y [expr {$index-1}]]
		set y1 [expr {$net::topBorder+($net::topTick-$y1)/10*($magMajorTick)}]
		set y2 [lindex $y $index]
		set y2 [expr {$net::topBorder+($net::topTick-$y2)/10*($magMajorTick)}]
		
		#puts "Debug1: $x1 $x2 $y1 $y2 index: $index [llength $net::xValues] $length [llength $net::xFreq] \ 
		#[llength $net::testFrequencies] [llength $net::yPhase]"
		#length of yMag can be larger than length of xValues
		if { [lindex $net::quality $index] == 1 } {
			.net.graphs.mag create line	\
				$x1 $y1 $x2 $y2	\
				-tag magTag	\
				-fill "lawn green"	\
				-width 2	
		} else {
			.net.graphs.mag create line	\
				$x1 $y1 $x2 $y2	\
				-tag magTag	\
				-fill "tomato"	\
				-width 2	
				#-dash .
		}
	}
	
	.net.graphs.mag delete resonantTag
	if {$net::resonantEnable} {
		net::findResonantPeak
	}

}

proc net::plotRefMag {} {

	if {$net::referenceEnabled0} {
		net::plotOneRefMag {0}
	} 
	if {$net::referenceEnabled1} {
		net::plotOneRefMag {1}
	} 
	if {$net::referenceEnabled2} {
		net::plotOneRefMag {2}
	} 
	if {$net::referenceEnabled3} {
		net::plotOneRefMag {3}
	} 

	# IS mod, below is the old code for only one reference curve

	# #Make sure the reference plot is enabled
	# if {!$net::referenceEnabled} {return}

	# set y $net::refMag

	# set length [llength $y]
	# if {$length < 2} {return}
	
	# .net.graphs.mag delete refMagTag

	# net::yScale mag
	
	# #Determine how many ticks to display
	# set ticks [expr {($net::topTick-$net::botTick)/10}]
	# set magMajorTick [expr {$net::plotHeight/$ticks}]
	
	# #Determine which decade the start frequency is in
	# set startDecade [expr round(floor($net::startValuePow))]
	
	# #Determine which decade the end frequency is in
	# set endDecade [expr {floor(log10($net::endFrequency))}]

	# #Determine how many decades we are going to span
	# #set decadeSpan [expr {$endDecade-$startDecade+1}]
	# if {[expr {abs($net::endValuePow-int($net::endValuePow))}] > 0} {
	# 		set decadeSpan [expr {$endDecade-$startDecade+1}]
	# } else {
	# 	set decadeSpan [expr {$endDecade-$startDecade}]
	# }
	
	
	# #Calculate the corresponding x location for this frequency
	# set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
	
	# for {set index 1} {$index < $length} {incr index} {
	
	# 	#Get the frequency value for this sample
	# 	set temp [lindex $net::refFreq [expr {$index-1}]]
	# 	if {$net::frequencyStepMode == "log"} {
	# 		set currentX [expr {$::net::leftBorder+log($temp/(pow(10,floor($net::startValuePow))))/log(10)*$decadeWidth}]
	# 		set x1 [expr {round($currentX)}]
	# 	} else {
	# 		set x1 [expr {$net::leftBorder+($temp-$net::startFrequency)/($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
	# 	}
		
	# 	#Get the frequency value for this sample
	# 	set temp [lindex $net::refFreq $index]
	# 	#Calculate the corresponding x location for this frequency
	# 	if {$net::frequencyStepMode == "log"} {
	# 		set currentX [expr {$::net::leftBorder+log($temp/(pow(10,floor($net::startValuePow))))/log(10)*$decadeWidth}]
	# 		set x2 [expr {round($currentX)}]
	# 	} else {
	# 		set x2 [expr {$net::leftBorder+($temp-$net::startFrequency)/($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
	# 	}
		
	# 	set y1 [lindex $y [expr {$index-1}]]
	# 	set y1 [expr {$net::topBorder+($net::topTick-$y1)/10*($magMajorTick)}]
	# 	set y2 [lindex $y $index]
	# 	set y2 [expr {$net::topBorder+($net::topTick-$y2)/10*($magMajorTick)}]
		
	# 	if { [lindex $net::refQuality $index] == 1 } {
	# 		.net.graphs.mag create line	\
	# 			$x1 $y1 $x2 $y2	\
	# 			-tag refMagTag	\
	# 			-fill "light grey"	\
	# 			-width 2	
	# 	} else {
	# 		.net.graphs.mag create line	\
	# 			$x1 $y1 $x2 $y2	\
	# 			-tag refMagTag	\
	# 			-fill "dark salmon"	\
	# 			-width 2	
	# 			#-dash .
	# 	}

	# }

}

proc net::plotOneRefMag {k} {

	if {![winfo exists .net.graphs.mag]} {return}

	switch $k {
		0 {
			set net::refMag $net::refMag0
			set net::refPhase $net::refPhase0
			set net::refFreq $net::refFreq0
			set net::refQuality $net::refQuality0
			set net::referenceColor $net::referenceColor0
			set myreftag refMagTag0
		}
		1 {
			set net::refMag $net::refMag1
			set net::refPhase $net::refPhase1
			set net::refFreq $net::refFreq1
			set net::refQuality $net::refQuality1
			set net::referenceColor $net::referenceColor1
			set myreftag refMagTag1
		}
		2 {
			set net::refMag $net::refMag2
			set net::refPhase $net::refPhase2
			set net::refFreq $net::refFreq2
			set net::refQuality $net::refQuality2
			set net::referenceColor $net::referenceColor2
			set myreftag refMagTag2
		}
		3 {
			set net::refMag $net::refMag3
			set net::refPhase $net::refPhase3
			set net::refFreq $net::refFreq3
			set net::refQuality $net::refQuality3
			set net::referenceColor $net::referenceColor3
			set myreftag refMagTag3
		}
	}	

	#Remove the old curve first, so an empty slot leaves nothing behind
	.net.graphs.mag delete $myreftag

	set y $net::refMag
	set length [llength $y]
	if {$length < 2} {return}

	net::yScale mag
	
	#Determine how many ticks to display
	set ticks [expr {($net::topTick-$net::botTick)/10}]
	set magMajorTick [expr {$net::plotHeight/$ticks}]
	
	#Determine which decade the start frequency is in
	set startDecade [net::axisStartDecade]
	
	#Determine which decade the end frequency is in
	set endDecade [expr {floor(log10($net::endFrequency))}]

	#Determine how many decades we are going to span
	#set decadeSpan [expr {$endDecade-$startDecade+1}]
	#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
	set decadeSpan [net::axisDecadeSpan]
	
	
	#Calculate the corresponding x location for this frequency
	set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
	
	for {set index 1} {$index < $length} {incr index} {
	
		#Get the frequency value for this sample
		set temp [lindex $net::refFreq [expr {$index-1}]]
		if {$net::frequencyStepMode == "log"} {
			set currentX [expr {$::net::leftBorder+log($temp/(pow(10,[net::axisStartDecade])))/log(10)*$decadeWidth}]
			set x1 [expr {round($currentX)}]
		} else {
			set x1 [expr {$net::leftBorder+($temp-$net::startFrequency)/double($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
		}
		
		#Get the frequency value for this sample
		set temp [lindex $net::refFreq $index]
		#Calculate the corresponding x location for this frequency
		if {$net::frequencyStepMode == "log"} {
			set currentX [expr {$::net::leftBorder+log($temp/(pow(10,[net::axisStartDecade])))/log(10)*$decadeWidth}]
			set x2 [expr {round($currentX)}]
		} else {
			set x2 [expr {$net::leftBorder+($temp-$net::startFrequency)/double($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
		}
		
		set y1 [lindex $y [expr {$index-1}]]
		set y1 [expr {$net::topBorder+($net::topTick-$y1)/10*($magMajorTick)}]
		set y2 [lindex $y $index]
		set y2 [expr {$net::topBorder+($net::topTick-$y2)/10*($magMajorTick)}]
		
		if { [lindex $net::refQuality $index] == 1 } {
			.net.graphs.mag create line	\
				$x1 $y1 $x2 $y2	\
				-tag $myreftag	\
				-fill "$net::referenceColor" \
				-width 2	
		} else {
			.net.graphs.mag create line	\
				$x1 $y1 $x2 $y2	\
				-tag $myreftag	\
				-fill "dark salmon"	\
				-width 2	
				#-dash .
		}

	}

}

# net::wrapPhase
#
# Phase in degrees, moved by whole turns into the phase axis range (phaseOffset-360, phaseOffset].
# Stored phases keep the range they were measured with; they are only wrapped for drawing.
proc net::wrapPhase {phase} {
	return [expr {$phase + 360.0*floor(($net::phaseOffset - $phase)/360.0)}]
}

proc net::plotPhase {} {
	
	if {![winfo exists .net.graphs.phase]} {return}

	#Get the phase values from the analysis variable
	set y $net::yPhase
	
	#Make sure we have at least 2 points to plot (and never read past xFreq)
	set length [expr {min([llength $y], [llength $net::xFreq])}]

	#Clear the display (also when there is nothing to draw, so no old curve stays behind)
	.net.graphs.phase delete phaseTag
	if {$length < 2} {return}
	
	#Plot data points
	set plotData {}
	for {set index 1} {$index < $length} {incr index} {
		set x1 [net::convertFrequencyToCoordinate [lindex $net::xFreq [expr {$index-1}]]]
		set x2 [net::convertFrequencyToCoordinate [lindex $net::xFreq $index]]
		#Wrap into the current phase axis range; where the curve passes the top or bottom of
		#the axis it continues at the other edge, so that segment is left out
		set p1 [net::wrapPhase [lindex $y [expr {$index-1}]]]
		set p2 [net::wrapPhase [lindex $y $index]]
		if {abs($p2 - $p1) > 180} {continue}
		set y1 [expr {$net::topBorder + ($net::plotHeight/2.0)- (($p1+180-$net::phaseOffset)/360)*$net::plotHeight}]
		set y2 [expr {$net::topBorder + ($net::plotHeight/2.0)- (($p2+180-$net::phaseOffset)/360)*$net::plotHeight}]
		
		if {[lindex $net::quality $index] == 1} {
			.net.graphs.phase create line	\
				$x1 $y1 $x2 $y2	\
				-tag phaseTag	\
				-fill "sky blue"	\
				-width 2
		} else {
			.net.graphs.phase create line	\
				$x1 $y1 $x2 $y2	\
				-tag phaseTag	\
				-fill "tomato"	\
				-width 2	
				#-dash .
		}

	}
}

proc net::plotRefPhase {} {

	if {$net::referenceEnabled0} {
		net::plotOneRefPhase {0}
	} 
	if {$net::referenceEnabled1} {
		net::plotOneRefPhase {1}
	} 
	if {$net::referenceEnabled2} {
		net::plotOneRefPhase {2}
	} 
	if {$net::referenceEnabled3} {
		net::plotOneRefPhase {3}
	} 
}

proc net::plotOneRefPhase {k} {

	if {![winfo exists .net.graphs.phase]} {return}

	switch $k {
		0 {
			set net::refMag $net::refMag0
			set net::refPhase $net::refPhase0
			set net::refFreq $net::refFreq0
			set net::refQuality $net::refQuality0
			set net::referenceColor $net::referenceColor0
			set myreftag refPhaseTag0
		}
		1 {
			set net::refMag $net::refMag1
			set net::refPhase $net::refPhase1
			set net::refFreq $net::refFreq1
			set net::refQuality $net::refQuality1
			set net::referenceColor $net::referenceColor1
			set myreftag refPhaseTag1
		}
		2 {
			set net::refMag $net::refMag2
			set net::refPhase $net::refPhase2
			set net::refFreq $net::refFreq2
			set net::refQuality $net::refQuality2
			set net::referenceColor $net::referenceColor2
			set myreftag refPhaseTag2
		}
		3 {
			set net::refMag $net::refMag3
			set net::refPhase $net::refPhase3
			set net::refFreq $net::refFreq3
			set net::refQuality $net::refQuality3
			set net::referenceColor $net::referenceColor3
			set myreftag refPhaseTag3
		}
	}	
	
	#Make sure the reference plot is enabled
	#if {!$net::referenceEnabled} {return}
	
	#Get the phase values from the analysis variable
	set y $net::refPhase

	#Clear the display (first, so an empty slot leaves nothing behind)
	.net.graphs.phase delete $myreftag

	#Make sure we have at least 2 points to plot
	set length [llength $y]
	if {$length < 2} {return}
	
	#Determine which decade the start frequency is in
	set startDecade [net::axisStartDecade]
	
	#Determine which decade the end frequency is in
	set endDecade [expr {floor(log10($net::endFrequency))}]

	#Determine how many decades we are going to span
	#set decadeSpan [expr {$endDecade-$startDecade+1}]
	#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
	set decadeSpan [net::axisDecadeSpan]
	
	#Calculate the corresponding x location for this frequency
	set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
	
	#Plot data points
	set plotData {}
	for {set index 1} {$index < $length} {incr index} {
		#Get the frequency value for this sample
		set temp [lindex $net::refFreq [expr {$index-1}]]
		if {$net::frequencyStepMode == "log"} {
			set currentX [expr {$::net::leftBorder+log($temp/(pow(10,[net::axisStartDecade])))/log(10)*$decadeWidth}]
			set x1 [expr {round($currentX)}]
		} else {
			set x1 [expr {$net::leftBorder+($temp-$net::startFrequency)/double($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
		}
		
		#Get the frequency value for this sample
		set temp [lindex $net::refFreq $index]
		#Calculate the corresponding x location for this frequency
		if {$net::frequencyStepMode == "log"} {
			# puts $temp
			# if {$temp eq {}} {
   #  			puts "Empty records"
			# }
			set currentX [expr {$::net::leftBorder+log($temp/(pow(10,[net::axisStartDecade])))/log(10.0)*$decadeWidth}]
			set x2 [expr {round($currentX)}]
		} else {
			set x2 [expr {$net::leftBorder+($temp-$net::startFrequency)/double($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
		}
		
		#Wrap into the current phase axis range (see net::plotPhase)
		set p1 [net::wrapPhase [lindex $y [expr {$index-1}]]]
		set p2 [net::wrapPhase [lindex $y $index]]
		if {abs($p2 - $p1) > 180} {continue}
		set y1 [expr {$net::topBorder + ($net::plotHeight/2.0)- (($p1+180-$net::phaseOffset)/360)*$net::plotHeight}]
		set y2 [expr {$net::topBorder + ($net::plotHeight/2.0)- (($p2+180-$net::phaseOffset)/360)*$net::plotHeight}]
		
		# puts "$index $length $x1 $x2 $y1 $y2 $net::startValuePow"

		if {[lindex $net::refQuality $index] == 1} {
			.net.graphs.phase create line	\
				$x1 $y1 $x2 $y2	\
				-tag $myreftag	\
				-fill "$net::referenceColor"	\
				-width 2
		} else {
			.net.graphs.phase create line	\
				$x1 $y1 $x2 $y2	\
				-tag $myreftag	\
				-fill "dark salmon"	\
				-width 2	
				#-dash .
		}
	}
}

proc net::yScale {graph} {
	variable referenceEnabled
	variable myTicksMajorColor
	variable myTicksMinorColor

	if {$graph == "mag"} {

		if {$net::useManualGainRange == 1} {
			#Range typed in the Gain Axis panel (or set from the plot's right-click menu)
			set topTick $net::manualMaximumGainAxis
			set botTick $net::manualMinimumGainAxis
		} else {
			#Autorange: the measurement plus every reference that is on screen,
			#with 5 dB of space above the maximum and below the minimum
			set values $net::yMag
			for {set n 0} {$n < 4} {incr n} {
				if {[set net::referenceEnabled$n]} {
					set values [concat $values [set net::refMag$n]]
				}
			}
			if {[llength $values] > 0} {
				set maximum [tcl::mathfunc::max {*}$values]
				set minimum [tcl::mathfunc::min {*}$values]
				set topTick [expr {ceil($maximum + 5)}]
				set botTick [expr {floor($minimum - 5)}]
			} else {
				#Nothing measured yet, keep the last range
				set topTick $net::manualMaximumGainAxis
				set botTick $net::manualMinimumGainAxis
			}
			set net::manualMinimumGainAxis $botTick
			set net::manualMaximumGainAxis $topTick
		}

		#Doubles, so every (top-bot)/10 in the plotting code is a real division,
		#and the axis always has some height
		set topTick [expr {double($topTick)}]
		set botTick [expr {double($botTick)}]
		if {$topTick <= $botTick} {
			set botTick [expr {$topTick - 10.0}]
		}
		set net::topTick $topTick
		set net::botTick $botTick

		#Show the range in use in the Gain Axis panel, unless the user is editing that box
		net::showGainRange $topTick $botTick

		#Labelled gridlines at round values: the smallest step from the list that gives
		#at most 12 lines, then one unlabelled dashed line halfway between them
		set range [expr {$topTick-$botTick}]
		set majorStep 100
		foreach step {1 2 5 10 20 50} {
			if {$range/$step <= 12} {
				set majorStep $step
				break
			}
		}
		set minorStep [expr {$majorStep/2.0}]

		#Draw the scale
		.net.graphs.mag delete magScale
		set firstLine [expr {int(ceil($botTick/$minorStep - 1e-9))}]
		set lastLine [expr {int(floor($topTick/$minorStep + 1e-9))}]
		for {set k $firstLine} {$k <= $lastLine} {incr k} {
			set value [expr {$k*$minorStep}]
			set y [expr {$net::topBorder + ($topTick-$value)/$range*$net::plotHeight}]
			#Every second line is a multiple of the major step
			if {$k % 2 == 0} {
				.net.graphs.mag create text	\
					[expr {$net::leftBorder - 15}] $y	\
					-text [net::formatGainValue $value]	\
					-font {-size 10}	\
					-tag magScale \
					-fill "white"
				.net.graphs.mag create line	\
					$net::leftBorder $y	\
					[expr {$net::leftBorder+$net::plotWidth}] $y	\
					-tag magScale \
					-fill $myTicksMajorColor
			} else {
				# IS addition, minor ticks
				.net.graphs.mag create line	\
					$net::leftBorder $y	\
					[expr {$net::leftBorder+$net::plotWidth}] $y	\
					-tag magScale \
					-fill $myTicksMajorColor \
					-dash {2 2}
			}
		}
	} elseif {$graph == "phase"} {

		#Delete any previous markings
		.net.graphs.phase delete phaseScale

		#Split the display into 90 degree increments
		set phaseMajorTick [expr {$net::plotHeight/4}]
		
		#Draw the horizontal ticks
		for {set i 0} {$i< 5} {incr i} {
			set y [expr {$net::topBorder + $i*$phaseMajorTick}]
			.net.graphs.phase create text	\
				[expr {$net::leftBorder - 15}] $y	\
				-text [expr {$net::phaseOffset-90*$i}] 	\
				-font {-size 10}	\
				-tag phaseScale \
				-fill "white"
			.net.graphs.phase create line	\
				$net::leftBorder $y	\
				[expr {$net::leftBorder+$net::plotWidth}] $y	\
				-tag phaseScale \
				-fill $myTicksMajorColor
		}

		# IS addition draw the horizontal MINOR ticks
		for {set i 0} {$i< 4} {incr i} {
			set y [expr {$net::topBorder + $i*$phaseMajorTick + $phaseMajorTick/2.0}]
			.net.graphs.phase create text	\
				[expr {$net::leftBorder - 15}] $y	\
				-text [expr {$net::phaseOffset-90*$i - 45}] 	\
				-font {-size 9}	\
				-tag phaseScale \
				-fill $myTicksMajorColor
			
			.net.graphs.phase create line	\
				$net::leftBorder $y	\
				[expr {$net::leftBorder+$net::plotWidth}] $y	\
				-tag phaseScale \
				-fill $myTicksMajorColor \
				-dash {2 2}

			for {set j 1} {$j< 6} {incr j} {
				if {$j != 3} {
				set y [expr {$net::topBorder + $i*$phaseMajorTick + $j*$phaseMajorTick/6.0}]
				# .net.graphs.phase create text	\
				# 	[expr {$net::leftBorder - 15}] $y	\
				# 	-text [expr {$net::phaseOffset-90*$i - 45}] 	\
				# 	-font {-size 10}	\
				# 	-tag phaseScale \
				# 	-fill $myTicksMajorColor
				.net.graphs.phase create line	\
					$net::leftBorder $y	\
					[expr {$net::leftBorder+$net::plotWidth}] $y	\
					-tag phaseScale \
					-fill $myTicksMinorColor \
					-dash {2 2}
				}
			}
		}
		
		# IS addition, redraw the phase plots
		net::plotPhase
		net::plotRefPhase
		# save the new phase shift to the file
		#net::saveSweepParameterSettings
	}

}

proc net::clearPlots {} {
	
	.net.graphs.mag delete magTag
	.net.graphs.phase delete phaseTag

}

proc net::findMax {dataA dataB} {
	
	set max 0
	foreach datumA $dataA datumB $dataB {
		if {$datumA > $max} {
			set max $datumA
		}
		if {$datumB > $max} {
			set max $datumB
		}
	}
	
	return $max

}

# IS addition, find max over the data in only one channel
proc net::findMaxOneChannel {dataA} {
	
	set max 0
	foreach datumA $dataA {
		if {$datumA > $max} {
			set max $datumA
		}
	}
	
	return $max

}

# IS addition, find min over the data in only one channel
proc net::findMinOneChannel {dataA} {
	
	set min 0
	foreach datumA $dataA {
		if {$datumA < $min} {
			set min $datumA
		}
	}
	
	return $min

}

proc net::updateScopeDisplay {} {

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set sampleDepth 1024
		#set sigMax 2047.0
	} else {
		set sampleDepth 4096
		#set sigMax 1023.0
	}

	set dataA [lindex $scope::scopeData 0]
	set dataB [lindex $scope::scopeData 1]
	
	set averageA [calculateAverage $dataA]
	set averageB [calculateAverage $dataB]

	set sigMax [findMax $dataA $dataB]
	if {$sigMax < 128} {
		set sigMax 1024
	}
	
	for {set i 1} {$i < $sampleDepth} {incr i} {
		set j [expr {$i-1}]
		if {([lindex $dataA $j] < $averageA) && ([lindex $dataA $i] > $averageA)} {
			set startPoint $i
			break
		}
	}

	.net.scope.display delete netWaveA
	.net.scope.display delete netWaveB
	.net.scope.display delete netSineRef
	.net.scope.display delete netCosRef

	
	#Plot Sine Ref

	set myScale 1024
	set plotData {}
	for {set i 0} {$i < $myScale} {incr i} {
		#lappend plotData [expr {$i/($sampleDepth/$net::scopePlotWidth)}]
		lappend plotData [expr {$i * 1.0/($myScale/$net::scopePlotWidth)}]
		#set datum [lindex $net::sineRef [expr {round($i* 1.0/($myScale/$net::scopePlotWidth))}]]
		set datum [expr {-[lindex $net::sineRef $i]}]
		
		#set datum [lindex $dataA [expr {$i+$startPoint}]]
		lappend plotData [expr {$net::scopePlotHeight/2+$datum*30}]
	}
	.net.scope.display create line	\
		$plotData	\
		-tag netSineRef	\
		-fill green 
		#-dash .

	# set plotData {}
	# for {set i 0} {$i < $myScale} {incr i} {
	# 	#lappend plotData [expr {$i/($sampleDepth/$net::scopePlotWidth)}]
	# 	lappend plotData [expr {$i * 1.0/($myScale/$net::scopePlotWidth)}]
	# 	#set datum [lindex $net::cosRef [expr {round($i* 1.0/($myScale/$net::scopePlotWidth))}]]
	# 	set datum [expr {-[lindex $net::cosRef $i]}]
	# 	#set datum [lindex $dataA [expr {$i+$startPoint}]]
	# 	lappend plotData [expr {$net::scopePlotHeight/2+$datum*30}]
	# }
	# .net.scope.display create line	\
	# 	$plotData	\
	# 	-tag netCosRef	\
	# 	-fill "powder blue" 
	# 	#-dash .

	#Plot channel A waveform
	set plotData {}
	for {set i 0} {$i < $myScale} {incr i} {
		#lappend plotData [expr {$i/($sampleDepth/$net::scopePlotWidth)}]
		lappend plotData [expr {$i * 1.0/($myScale/$net::scopePlotWidth)}]
		#set datum [lindex $dataA [expr {round($i* 1.0/($myScale/$net::scopePlotWidth))}]]
		set datum [lindex $dataA $i]
		#set datum [lindex $dataA [expr {$i+$startPoint}]]
		set datum [expr {$datum-$averageA}]
		lappend plotData [expr {$net::scopePlotHeight/2+$datum/($sigMax/$net::scopePlotHeight)}]
	}
	.net.scope.display create line	\
		$plotData	\
		-tag netWaveA	\
		-fill yellow

	.net.scope.display delete xaxis
	.net.scope.display create line	\
		0 [expr {$net::scopePlotHeight /2}] $net::scopePlotWidth [expr {$net::scopePlotHeight /2}]	\
		-tag xaxis	\
		-fill gold

	#Plot channel B waveform
	set plotData {}
	for {set i 0} {$i < $myScale} {incr i} {
		#lappend plotData [expr {$i/($sampleDepth/$net::scopePlotWidth)}]
		lappend plotData [expr {$i * 1.0/($myScale/$net::scopePlotWidth)}]
		#set datum [lindex $dataB [expr {round($i* 1.0/($myScale/$net::scopePlotWidth))}]]
		set datum [lindex $dataB $i]
		#set datum [lindex $dataB [expr {$i+$startPoint}]]
		set datum [expr {$datum-$averageB}]
		lappend plotData [expr {$net::scopePlotHeight/2+$datum/($sigMax/$net::scopePlotHeight)}]
	}
	.net.scope.display create line	\
		$plotData	\
		-tag netWaveB	\
		-fill cyan
	
	update

}

#Save current network data as refence plot
proc net::saveReference {} {

	set net::refMag $net::yMag
	set net::refPhase $net::yPhase
	set net::refFreq $net::xFreq
	set net::refQuality $net::quality
}
# net::saveReferenceSlot
#
# Stores the current measurement as reference n (0..3) and redraws the plots, so a reference
# that is shown changes on screen straight away (also when saved from the View menu).
# Without a measurement the slot is left as it is: saving nothing used to empty the slot while
# its old curve stayed on screen.
proc net::saveReferenceSlot {n} {
	set length [expr {min([llength $net::yMag], [llength $net::xFreq])}]
	if {$length < 2} {
		tk_messageBox -title "Save Reference" -icon warning -type ok	\
			-message "There is no measurement to save yet.\nRun a sweep first; reference ($n) was not changed."
		return
	}
	set net::refMag$n [lrange $net::yMag 0 [expr {$length-1}]]
	set net::refPhase$n [lrange $net::yPhase 0 [expr {$length-1}]]
	set net::refFreq$n [lrange $net::xFreq 0 [expr {$length-1}]]
	set net::refQuality$n [lrange $net::quality 0 [expr {$length-1}]]
	net::toggleReference
}
proc net::saveReference0 {} {net::saveReferenceSlot 0}
proc net::saveReference1 {} {net::saveReferenceSlot 1}
proc net::saveReference2 {} {net::saveReferenceSlot 2}
proc net::saveReference3 {} {net::saveReferenceSlot 3}

# net::clearMeasurement
#
# View menu "Clear Bode Plots": removes the measured curves and their data, so they don't come
# back on the next redraw (it used to only clear the screen).  References are kept.
proc net::clearMeasurement {} {
	if {$net::analyzeEnable} {
		tk_messageBox -title "Clear Bode Plots" -icon warning -type ok	\
			-message "Stop the sweep before clearing the plots."
		return
	}
	set net::xFreq {}
	set net::yMag {}
	set net::yPhase {}
	set net::quality {}
	if {![winfo exists .net.graphs.mag]} {return}
	net::clearPlots
	.net.graphs.mag delete resonantTag
	net::toggleReference
}

proc net::toggleReference {} {

	if {![winfo exists .net.graphs.mag]} {return}

	#Remove the curves of references that are switched off
	for {set n 0} {$n < 4} {incr n} {
		if {![set net::referenceEnabled$n]} {
			.net.graphs.mag delete refMagTag$n
			.net.graphs.phase delete refPhaseTag$n
		}
	}

	#Autorange depends on which references are shown, so redraw the whole gain plot (axis,
	#measurement, references, -NdB line and peak marker) and the reference phase curves
	net::replotGain
	net::plotRefPhase

	# old implementation with only one single reference slot
	# if {$net::referenceEnabled} {
	# 	net::plotRefMag
	# 	net::plotRefPhase
	# } else {
	# 	.net.graphs.mag delete refMagTag
	# 	.net.graphs.phase delete refPhaseTag
	# }

}

proc net::setStartFrequency {} {

	#Dialog box for new frequency
	set newFreq [Dialog_Prompt newFstart "Set Start Frequency:"]
	
	if {$newFreq == ""} {return}
	
	#Make sure that we got a valid frequency setting
	#(a finite number: NaN/Inf passed "string is double" and made roundFrequency fail)
	if { [net::cfgNumberIn $newFreq 0.0 1e12 1] } {
		#Compare the rounded value, otherwise start and end can still end up equal
		set newFreq [net::roundFrequency $newFreq]
		if { $newFreq >= 0.1 && $newFreq < $net::endFrequency} {
			set net::startValuePow [expr {log10($newFreq)}]
			set net::startFrequency $newFreq
			net::clearPlots
			net::updateStartValue $net::startValuePow
		} else {
			tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency out of range.  Start frequency must be greater than 0.1Hz\nand less than the end frequency."	\
			-type ok			\
			-icon warning
		}
	} else {
		tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency must be a number\nbetween 0.1 Hz and [cursor::formatFrequency [net::maxEndFrequency] 1]."	\
			-type ok			\
			-icon warning
	}
	

}

# net::maxEndFrequency
#
# The highest sweep end frequency for the connected device
proc net::maxEndFrequency {} {
	switch -- $::deviceType {
		mk2 {return 10E6}
		mini {return $net::miniMaxFrequency}
		default {return 200000.0}
	}
}

proc net::setEndFrequency {} {

	set freqMax [net::maxEndFrequency]
	set maxString [cursor::formatFrequency $freqMax 1]

	#Dialog box for new frequency
	set newFreq [Dialog_Prompt newFend "Set End Frequency:"]
	
	if {$newFreq == ""} {return}
	
	#Make sure that we got a valid frequency setting
	if { [net::cfgNumberIn $newFreq 0.0 1e12 1] } {
		set newFreq [net::roundFrequency $newFreq]
		if { $newFreq > $net::startFrequency && $newFreq <= $freqMax} {
			set net::endValuePow [expr {log10($newFreq)}]
			set net::endFrequency $newFreq
			net::clearPlots
			net::updateEndValue $net::endValuePow
		} else {
			tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency out of range.  End frequency must be less than $maxString \nand greater than the starting frequency."	\
			-type ok			\
			-icon warning
		}
	} else {
		tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency must be a number\nbetween 0.1 Hz and $maxString."	\
			-type ok			\
			-icon warning
	}
	

}

# net::decadeFrequencies
#
# Sweep frequencies for the "Per Decade" step option: pointsPerDecade points spaced evenly in Hz
# inside each decade, e.g. 18 per decade gives 100, 150, 200 ... 950, 1000, 1500 ...  So the
# range 100-200 Hz gets as many points as 900-1000 Hz.  The start and end frequencies are
# always measured, even when they are not on this grid.
proc net::decadeFrequencies {startFrequency endFrequency pointsPerDecade} {
	set frequencies [list $startFrequency]
	set firstDecade [expr {int(floor(log10($startFrequency)))}]
	set lastDecade [expr {int(floor(log10($endFrequency)))}]
	for {set decade $firstDecade} {$decade <= $lastDecade} {incr decade} {
		set base [expr {pow(10,$decade)}]
		for {set i 0} {$i < $pointsPerDecade} {incr i} {
			#Rounded to a micro-hertz so values like 300 are not stored as 299.99999999999997
			set frequency [expr {round($base*(1.0+9.0*$i/$pointsPerDecade)*1e6)/1e6}]
			#The margins keep grid points that rounding moved a hair across start or end
			if {($frequency > $startFrequency*1.000001) && ($frequency < $endFrequency*0.999999)} {
				lappend frequencies $frequency
			}
		}
	}
	lappend frequencies [expr {double($endFrequency)}]
	return $frequencies
}

# net::selectStepChoice
#
# Called by the Logarithmic / Per Decade / Linear buttons.  Both log options use the log axis.
proc net::selectStepChoice {} {
	if {$net::stepChoice eq "linear"} {
		set net::frequencyStepMode "linear"
	} else {
		set net::frequencyStepMode "log"
	}
	net::selectStepMode
}

proc net::selectStepMode {} {

	#Keep the GUI choice consistent with the mode, which Load Settings can also change
	if {$net::frequencyStepMode ne "log"} {
		set net::stepChoice "linear"
	} elseif {$net::stepChoice ni {log decade}} {
		set net::stepChoice "log"
	}

	if {$net::stepChoice == "decade"} {
		#Points per decade: the same 2..200 range as typing it in (net::setFrequencyStep).  The slider
		#used to allow only 9..90 in steps of 9, so a typed 20 was swept as 20 but shown and later
		#rewritten as 18.  Multiples of 9 still give round values (18 -> 100, 150, 200 ...).
		.net.controls.inputs.frequencyStep	configure	\
			-from 2		\
			-to 200		\
			-resolution 1	\
			-variable net::frequencyDecadePoints

		.net.controls.inputs.stepValue configure	\
			-textvariable net::frequencyDecadePoints

	} elseif {$net::frequencyStepMode == "log"} {
		#Resolution 0.001, so a typed step such as 1.115 is not rounded by the slider
		.net.controls.inputs.frequencyStep	configure	\
			-from [lindex $net::logStepRange 0]	\
			-to [lindex $net::logStepRange 1]	\
			-resolution 0.001	\
			-variable net::frequencyLogStep
			
		.net.controls.inputs.stepValue configure	\
			-textvariable net::frequencyLogStep
	
	} else {
		.net.controls.inputs.frequencyStep	configure	\
			-from [lindex $net::linStepRange 0]	\
			-to [lindex $net::linStepRange 1]	\
			-resolution 0.1	\
			-variable net::frequencyLinStep
			
		.net.controls.inputs.stepValue configure	\
			-textvariable net::frequencyLinStep
	}
	
	net::drawXScale

	#While buildNetalyzer is still running the graph canvases don't exist yet;
	#toggleOpMode redraws everything once the window is complete
	if {![winfo exists .net.graphs.mag]} {return}

	#IS addition, update all the plots
	net::update_xValues
	net::plotMag
	net::plotRefMag
	net::plotPhase
	net::plotRefPhase
	net::redrawminusNdB
}

proc net::setFrequencyStep {} {

	#Dialog box for new frequency
	set newStep [Dialog_Prompt newFstep "Set Frequency Step:"]
	
	if {$newStep == ""} {return}
	
	#Make sure that we got a valid frequency setting
	if {$net::stepChoice == "decade"} {
		if {[string is integer -strict $newStep] && ($newStep >= 2) && ($newStep <= 200)} {
			set net::frequencyDecadePoints $newStep
		} else {
			tk_messageBox	\
				-title "Invalid Step"	\
				-default ok		\
				-message "Points per decade must be a whole number between 2 and 200.\nMultiples of 9 (9, 18, 36, 90) give round frequencies."	\
				-type ok			\
				-icon warning
		}
	} elseif { [string is double -strict $newStep] } {
		if {$net::frequencyStepMode == "log"} {
			if {[net::cfgNumberIn $newStep {*}$net::logStepRange]} {
				set net::frequencyLogStep $newStep
			} else {
				tk_messageBox	\
					-title "Invalid Frequency"	\
					-default ok		\
					-message "Frequency out of range.  Logarithmic frequency step must be between 1.01 and 1.25"	\
					-type ok			\
					-icon warning
			}
		} else {
			if {[net::cfgNumberIn $newStep {*}$net::linStepRange]} {
				set net::frequencyLinStep $newStep
			} else {
				tk_messageBox	\
					-title "Invalid Frequency"	\
					-default ok		\
					-message "Frequency out of range.  Linear frequency step must be between 0.1 and 100kHz"	\
					-type ok			\
					-icon warning
			}
		}
	} else {
		if {$net::frequencyStepMode == "log"} {
			tk_messageBox	\
				-title "Invalid Frequency"	\
				-default ok		\
				-message "Logarithmic frequency step must be a number\nbetween 1.01 and 1.25"	\
				-type ok			\
				-icon warning
		} else {
			tk_messageBox	\
				-title "Invalid Frequency"	\
				-default ok		\
				-message "Linear frequency step must be a number\nbetween 0.1 and 100000"	\
				-type ok			\
				-icon warning
		}
	}
	

}

proc net::updateMagCursor {xCoord yCoord} {

	#puts "$xCoord,$yCoord"
	.net.graphs.mag delete magCursor
	.net.graphs.phase delete phaseCursor

	# IS addition, more strict checking
	if {$xCoord < $net::leftBorder || $xCoord > [expr {$net::leftBorder + $net::plotWidth}] ||
	$yCoord < $net::topBorder || $yCoord > [expr {$net::topBorder + $net::plotHeight}]} {return}
	
	#Calculate the frequency coordinate
	if {$net::frequencyStepMode=="log"} {
		#Determine which decade the start frequency is in
		set startDecade [net::axisStartDecade]
		
		#Determine which decade the end frequency is in
		set endDecade [expr {floor(log10($net::endFrequency))}]

		#Determine how many decades we are going to span
		#set decadeSpan [expr {$endDecade-$startDecade+1}]
		#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
		set decadeSpan [net::axisDecadeSpan]
		
		set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
		
		set currentDecade [expr {$startDecade+($xCoord-$net::leftBorder)/$decadeWidth}]
		#puts "Current Decade $currentDecade"
		
		set f [expr {pow(10,$currentDecade)}]
		#puts "Frequency $f"
	} else {
		
		set f [expr {$net::startFrequency+1.0*($xCoord-$net::leftBorder)/$net::plotWidth*($net::endFrequency-$net::startFrequency)}]
		#puts "f $f"
	}

	if {$f > 1E6} {
		set freqText [format "%3.3f" [expr $f/1E6]]
		append freqText "M"
	} elseif { $f > 1E3} {
		set freqText [format "%3.3f" [expr $f/1E3]]
		append freqText "k"
	} else {
		set freqText [format "%3.3f" $f]
	}
	#append freqText "Hz"

	#Determine which side of the cursor to position the reading
	if {$xCoord < [expr {$net::plotWidth/2.0}]} {
		set anchorPos "w"
		set anchorX [expr {$xCoord+7}]
	} else {
		set anchorPos "e"
		set anchorX [expr {$xCoord-7}]
	}

	# .net.graphs.mag create text 	\
	# 	$anchorX [expr {$yCoord-5}]	\
	# 	-text $freqText	\
	# 	-font {-size -12 -weight bold}	\
	# 	-fill "white smoke"	\
	# 	-anchor $anchorPos	\
	# 	-tag magCursor
		
	.net.graphs.mag create rect [expr {$xCoord - 28}] \
		[expr {$net::topBorder + $net::plotHeight + 18}] \
		[expr {$xCoord + 28}] \
		[expr {$net::topBorder + $net::plotHeight +3}] \
		-fill "dark slate gray" -outline "white smoke" -tag magCursor

	.net.graphs.mag create text	\
		$xCoord [expr {$net::topBorder + $net::plotHeight + 10}]	\
		-text $freqText	\
		-font {-size -11 -weight bold}	\
		-fill "gold"	\
		-tag magCursor

	.net.graphs.mag create line	\
		$xCoord $net::topBorder $xCoord [expr {$net::topBorder + $net::plotHeight}] \
		-fill "gold"	\
		-tag magCursor 
		#-dash .

	# IS addition, crate the same frequency line on the phase plot
		.net.graphs.phase create rect [expr {$xCoord - 28}] \
		[expr {$net::topBorder + $net::plotHeight + 18}] \
		[expr {$xCoord + 28}] \
		[expr {$net::topBorder + $net::plotHeight +3}] \
		-fill "dark slate gray" -outline "white smoke" -tag phaseCursor

	.net.graphs.phase create text	\
		$xCoord [expr {$net::topBorder + $net::plotHeight + 10}]	\
		-text $freqText	\
		-font {-size -11 -weight bold}	\
		-fill "gold"	\
		-tag phaseCursor

	.net.graphs.phase create line	\
		$xCoord $net::topBorder $xCoord [expr {$net::topBorder + $net::plotHeight}] \
		-fill "gold"	\
		-tag phaseCursor 
		#-dash .

	# IS addition, find the phase that corresponds to that frequency and plot it n the phase plot
	set phaseValue -400
	lassign [net::cursorCurve phase] tempFreq tempPhase
	for {set i 0} {$i < [expr {[llength $tempPhase] - 1}]} {incr i} {
		set f0 [lindex $tempFreq $i]
		set f1 [lindex $tempFreq [expr {$i + 1}]]
			#puts "phase $phaseValue $f0 $f1"

		if {$f >= $f0 && $f <= $f1} {
			#linear interpolation of the phase, the two values taken less than half a turn apart,
			#then wrapped into the current phase axis range
			set ph0 [lindex $tempPhase $i]
			set ph1 [lindex $tempPhase [expr {$i + 1}]]
			set ph1 [expr {$ph1 + 360.0*round(($ph0 - $ph1)/360.0)}]
			set phaseValue [net::wrapPhase [expr {($ph1 - $ph0) / ($f1 - $f0) * ($f - $f0) + $ph0}]]
			#puts "$ph0 $ph1 $f0 $f1 $phaseValue"
		}
	} 

	if {$phaseValue > -400} {
		set y1 [expr {$net::topBorder + ($net::plotHeight/2.0)- (($phaseValue+180-$net::phaseOffset)/360)*$net::plotHeight}]
		set phaseText [format %.1f [expr {$phaseValue }]]

		# box around phase value	
		.net.graphs.phase create rect [expr {5}] \
			[expr {$y1-8}] \
			[expr {$net::leftBorder +9}] \
			[expr {$y1+8}] \
		-fill "dark slate gray" -outline "white smoke" -tag phaseCursor
	
		# phase value/label
		.net.graphs.phase create text 	\
			[expr {$net::leftBorder - 10}] [expr {$y1-0}]	\
			-text $phaseText	\
			-font {-size -11 -weight bold}	\
			-fill "gold"	\
			-tag phaseCursor
	
		# phase line
		.net.graphs.phase create line	\
			[expr {$net::leftBorder + 9}] $y1 [expr {$net::leftBorder + $net::plotWidth}] $y1	\
			-fill "gold"	\
			-tag phaseCursor 
			#-dash .
	}


	if {($net::topTick == 0) && ($net::botTick == 0)} {
		return
	}
	
	#Determine the amplitude reading
	
	set amp [expr {$net::topTick+1.0*($yCoord-$net::topBorder)/($net::plotHeight)*($net::botTick-$net::topTick)}]
	
	set ampText [format %.2f $amp]
	#append ampText "dB"
	
	# .net.graphs.mag create text	\
	# 	$anchorX [expr {$yCoord+10}]	\
	# 	-text $ampText	\
	# 	-font {-size -12 -weight bold}	\
	# 	-fill "white smoke"	\
	# 	-anchor $anchorPos	\
	# 	-tag magCursor
	.net.graphs.mag create rect [expr {5}] \
		[expr {$yCoord-8}] \
		[expr {$net::leftBorder +13}] \
		[expr {$yCoord+8}] \
		-fill "dark slate gray" -outline "white smoke" -tag magCursor

	.net.graphs.mag create line	\
		[expr {$net::leftBorder +13}] $yCoord [expr {$net::leftBorder + $net::plotWidth}] $yCoord	\
		-fill "gold"	\
		-tag magCursor 
		#-dash .

	.net.graphs.mag create text 	\
		[expr {$net::leftBorder - 10}] [expr {$yCoord-0}]	\
		-text $ampText	\
		-font {-size -11 -weight bold}	\
		-fill "gold"	\
		-tag magCursor

}

proc net::updatePhaseCursor {xCoord yCoord} {

	.net.graphs.phase delete phaseCursor
	.net.graphs.mag delete magCursor

	# IS addition, more strict checking
	if {$xCoord < $net::leftBorder || $xCoord > [expr {$net::leftBorder + $net::plotWidth}] ||
	$yCoord < $net::topBorder || $yCoord > [expr {$net::topBorder + $net::plotHeight}]} {return}
	
	#Calculate the frequency coordinate
	if {$net::frequencyStepMode=="log"} {
		#Determine which decade the start frequency is in
		set startDecade [net::axisStartDecade]
		
		#Determine which decade the end frequency is in
		set endDecade [expr {floor(log10($net::endFrequency))}]

		#Determine how many decades we are going to span
		#set decadeSpan [expr {$endDecade-$startDecade+1}]
		#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
		set decadeSpan [net::axisDecadeSpan]
		
		set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
		
		set currentDecade [expr {$startDecade+($xCoord-$net::leftBorder)/$decadeWidth}]
		
		set f [expr {pow(10,$currentDecade)}]
	} else {
		
		set f [expr {$net::startFrequency+1.0*($xCoord-$net::leftBorder)/$net::plotWidth*($net::endFrequency-$net::startFrequency)}]
		#puts "f $f"
	}

	if {$f > 1E6} {
		set freqText [format "%3.3f" [expr $f/1E6]]
		append freqText "M"
	} elseif { $f > 1E3} {
		set freqText [format "%3.3f" [expr $f/1E3]]
		append freqText "k"
	} else {
		set freqText [format "%3.3f" $f]
	}
	#append freqText "Hz"

	#Determine which side of the cursor to position the reading
	if {$xCoord < [expr {$net::plotWidth/2.0}]} {
		set anchorPos "w"
		set anchorX [expr {$xCoord+9}]
	} else {
		set anchorPos "e"
		set anchorX [expr {$xCoord-9}]
	}

	# .net.graphs.phase create text 	\
	# 	$anchorX [expr {$yCoord-7}]	\
	# 	-text $freqText	\
	# 	-font {-size -12 -weight bold}	\
	# 	-fill "white smoke"	\
	# 	-anchor $anchorPos	\
	# 	-tag phaseCursor
	

	#Determine the phase reading
	set phase [expr {$net::phaseOffset+(-360.0)*($yCoord-$net::topBorder)/($net::plotHeight)}]
	
	set phaseText [format %.1f $phase]
	#append phaseText "deg"
	
	# .net.graphs.phase create text	\
	# 	$anchorX [expr {$yCoord+12}]	\
	# 	-text $phaseText	\
	# 	-font {-size -12 -weight bold}	\
	# 	-fill "white smoke"	\
	# 	-anchor $anchorPos	\
	# 	-tag phaseCursor

	# box around frequency label
	.net.graphs.phase create rect [expr {$xCoord - 28}] \
		[expr {$net::topBorder + $net::plotHeight + 18}] \
		[expr {$xCoord + 28}] \
		[expr {$net::topBorder + $net::plotHeight +3}] \
		-fill "dark slate gray" -outline "white smoke" -tag phaseCursor

	# frequency text/label
	.net.graphs.phase create text	\
		$xCoord [expr {$net::topBorder + $net::plotHeight + 10}]	\
		-text $freqText	\
		-font {-size -11 -weight bold}	\
		-fill "gold"	\
		-tag phaseCursor

	# frequency line
	.net.graphs.phase create line	\
		$xCoord $net::topBorder $xCoord [expr {$net::topBorder + $net::plotHeight}] \
		-fill "gold"	\
		-tag phaseCursor 
		#-dash .

	# IS addition, creat the same frequency coursor in the magniture plot
	.net.graphs.mag create rect [expr {$xCoord - 28}] \
		[expr {$net::topBorder + $net::plotHeight + 18}] \
		[expr {$xCoord + 28}] \
		[expr {$net::topBorder + $net::plotHeight +3}] \
		-fill "dark slate gray" -outline "white smoke" -tag magCursor

	# frequency text/label
	.net.graphs.mag create text	\
		$xCoord [expr {$net::topBorder + $net::plotHeight + 10}]	\
		-text $freqText	\
		-font {-size -11 -weight bold}	\
		-fill "gold"	\
		-tag magCursor

	# frequency line
	.net.graphs.mag create line	\
		$xCoord $net::topBorder $xCoord [expr {$net::topBorder + $net::plotHeight}] \
		-fill "gold"	\
		-tag magCursor 
	

	# box around phase value	
	.net.graphs.phase create rect [expr {5}] \
		[expr {$yCoord-8}] \
		[expr {$net::leftBorder +9}] \
		[expr {$yCoord+8}] \
		-fill "dark slate gray" -outline "white smoke" -tag phaseCursor
	
	# phase value/label
	.net.graphs.phase create text 	\
		[expr {$net::leftBorder - 10}] [expr {$yCoord-0}]	\
		-text $phaseText	\
		-font {-size -11 -weight bold}	\
		-fill "gold"	\
		-tag phaseCursor
	
	# phase line
	.net.graphs.phase create line	\
		[expr {$net::leftBorder + 9}] $yCoord [expr {$net::leftBorder + $net::plotWidth}] $yCoord	\
		-fill "gold"	\
		-tag phaseCursor 
		#-dash .


	# IS addition, find the gain that corresponds to that frequency and plot it in the gain plot
	set magValue -400
	lassign [net::cursorCurve mag] tempFreq tempMag
	for {set i 0} {$i < [expr {[llength $tempMag] - 1}]} {incr i} {
		set f0 [lindex $tempFreq $i]
		set f1 [lindex $tempFreq [expr {$i + 1}]]

		if {$f >= $f0 && $f <= $f1} {
			#linear interpolation of the phase
			set m0 [lindex $tempMag $i]
			set m1 [lindex $tempMag [expr {$i + 1}]]
			set magValue [expr {($m1 - $m0) / ($f1 - $f0) * ($f - $f0) + $m0}]
			#puts "$m0 $m1 $f0 $f1 $magValue"
		}
	} 

	if {$magValue > -400} {
		set ticks [expr {($net::topTick-$net::botTick)/10}]
		set magMajorTick [expr {$net::plotHeight/$ticks}]
		set y1 [expr {$net::topBorder+($net::topTick-$magValue)/10*($magMajorTick)}]
		set magText [format %.2f [expr {$magValue}]]

		# box around phase value	
		.net.graphs.mag create rect [expr {5}] \
			[expr {$y1-8}] \
			[expr {$net::leftBorder +9}] \
			[expr {$y1+8}] \
		-fill "dark slate gray" -outline "white smoke" -tag magCursor
	
		# phase value/label
		.net.graphs.mag create text 	\
			[expr {$net::leftBorder - 10}] [expr {$y1-0}]	\
			-text $magText	\
			-font {-size -11 -weight bold}	\
			-fill "gold"	\
			-tag magCursor
	
		# phase line
		.net.graphs.mag create line	\
			[expr {$net::leftBorder + 9}] $y1 [expr {$net::leftBorder + $net::plotWidth}] $y1	\
			-fill "gold"	\
			-tag magCursor 
			#-dash .
	}
	





}

# IS addition, function that on the left click of the mouse in the Magnitude canvas plot the 
# horizontal like for the current gain value, the -3dB line and the vertical like where 
# those -3dB are happening. 
proc net::minusNdB {xCoord yCoord} {

	if {($net::topTick == 0) && ($net::botTick == 0)} {
		return
	}
	
	# find the gain value from which to compute -Ndb
	set net::minusNdB_value [expr {$net::topTick+1.0*($yCoord-$net::topBorder)/($net::plotHeight)*($net::botTick-$net::topTick)}]

	#The crossing frequencies are found on every redraw (net::findMinusNdBFrequencies), so they
	#follow a new sweep, a new N or another curve selected under "Cursors Read"
	net::redrawminusNdB
}

# net::findMinusNdBFrequencies
#
# Frequencies where the curve the cursors read crosses the -NdB level (clicked level minus N),
# rising or falling.  Interpolated on log(f) when the frequency axis is logarithmic.
proc net::findMinusNdBFrequencies {} {
	lassign [net::cursorCurve mag] freqs mags
	set level [expr {$net::minusNdB_value - $net::minusNdB}]
	set found {}
	for {set i 1} {$i < [llength $freqs]} {incr i} {
		set m0 [lindex $mags [expr {$i-1}]]
		set m1 [lindex $mags $i]
		#No crossing here, or a flat piece (no single crossing point)
		if {(($m0 - $level)*($m1 - $level) > 0) || ($m0 == $m1)} {continue}
		set f0 [lindex $freqs [expr {$i-1}]]
		set f1 [lindex $freqs $i]
		set t [expr {($level - $m0)/double($m1 - $m0)}]
		if {($net::frequencyStepMode eq "log") && ($f0 > 0) && ($f1 > 0)} {
			lappend found [expr {$f0*pow($f1/double($f0), $t)}]
		} else {
			lappend found [expr {$f0 + ($f1-$f0)*$t}]
		}
	}
	return $found
}

# IS addition, draws the NdB lines using the net::minusNdB_value and net::minusNdB_frequency
proc net::redrawminusNdB {} {
	
	if {![winfo exists .net.graphs.mag]} {return}

	set ticks [expr {($net::topTick-$net::botTick)/10}]
	if {$ticks > 0 && $net::minusNdB_value > -200} {
		set magMajorTick [expr {$net::plotHeight/$ticks}]
	
		set yCoord [expr {$net::topBorder+($net::topTick-$net::minusNdB_value)/10*($magMajorTick)}]

	.net.graphs.mag delete line3dB

	.net.graphs.mag create line	\
		[expr {$net::leftBorder}] $yCoord [expr {$net::leftBorder + $net::plotWidth}] $yCoord	\
		-fill "cyan"	\
		-tag line3dB 
		#-dash .

	.net.graphs.mag create rect [expr {5}] \
		[expr {$yCoord-8}] \
		[expr {$net::leftBorder +13}] \
		[expr {$yCoord+8}] \
		-fill "dark slate gray" -outline "white smoke" -tag line3dB

	set ampText [format %.2f $net::minusNdB_value]
	.net.graphs.mag create text 	\
		[expr {$net::leftBorder - 10}] [expr {$yCoord-0}]	\
		-text $ampText	\
		-font {-size -11 -weight bold}	\
		-fill "cyan"	\
		-tag line3dB

	set y1 [expr {$net::topBorder+($net::topTick-$net::minusNdB_value + $net::minusNdB)/10*($magMajorTick)}]

	.net.graphs.mag create line	\
		[expr {$net::leftBorder}] $y1 [expr {$net::leftBorder + $net::plotWidth}] $y1	\
		-fill "cyan"	\
		-tag line3dB 
		#-dash .

	set ampText [format %.2f [expr {$net::minusNdB_value-$net::minusNdB}]]

	.net.graphs.mag create rect [expr {5}] \
		[expr {$y1-8}] \
		[expr {$net::leftBorder +13}] \
		[expr {$y1+8}] \
		-fill "dark slate gray" -outline "white smoke" -tag line3dB

	.net.graphs.mag create text 	\
		[expr {$net::leftBorder - 10}] [expr {$y1-0}]	\
		-text $ampText	\
		-font {-size -11 -weight bold}	\
		-fill "cyan"	\
		-tag line3dB

	#Every crossing of the -NdB level on the current curve: both edges of a band-pass,
	#the single edge of a low-pass or high-pass
	set net::minusNdB_frequencies [net::findMinusNdBFrequencies]
	set net::minusNdB_frequency [expr {[llength $net::minusNdB_frequencies] ? [lindex $net::minusNdB_frequencies 0] : -1}]
	foreach frequency $net::minusNdB_frequencies {
		set freqText ""
		if {$frequency > 1E6} {
			set freqText [format "%3.3f" [expr {$frequency/1E6}]]
			append freqText "M"
		} elseif { $frequency > 1E3} {
			set freqText [format "%3.3f" [expr {$frequency/1E3}]]
			append freqText "k"
		} else {
			set freqText [format "%3.3f" $frequency]
		}

		set xCoord [net::convertFrequencyToCoordinate $frequency]

		#set xCoord [lindex $net::xValues $findex]
		.net.graphs.mag create rect [expr {$xCoord - 28}] \
			[expr {$net::topBorder + $net::plotHeight + 18}] \
			[expr {$xCoord + 28}] \
			[expr {$net::topBorder + $net::plotHeight +3}] \
		-fill "dark slate gray" -outline "white smoke" -tag line3dB

		.net.graphs.mag create text	\
		$xCoord [expr {$net::topBorder + $net::plotHeight + 10}]	\
		-text $freqText	\
		-font {-size -11 -weight bold}	\
		-fill "cyan"	\
		-tag line3dB

		.net.graphs.mag create line	\
			$xCoord $y1 $xCoord [expr {$net::topBorder + $net::plotHeight}] \
		-fill "cyan"	\
		-tag line3dB 
		#-dash .
		
		.net.graphs.mag create oval [expr {$xCoord -2}] [expr {$y1 - 2}] [expr {$xCoord + 2}] [expr {$y1 + 2}] -outline cyan \
    -fill black -tag line3dB
	}
	}
}	

# 	set ticks [expr {($net::topTick-$net::botTick) / 10}]
# 	set magMajorTick [expr {$net::plotHeight/$ticks}]
# 	set y1 [expr {$net::topBorder+($net::topTick-$amp + $net::minusNdB)/10*($magMajorTick)}]

# 	.net.graphs.mag create line	\
# 		[expr {$net::leftBorder}] $y1 [expr {$net::leftBorder + $net::plotWidth}] $y1	\
# 		-fill "cyan"	\
# 		-tag line3dB 
# 		#-dash .

# 	set ampText [format %.2f [expr {$amp-$net::minusNdB}]]

# 	.net.graphs.mag create rect [expr {5}] \
# 		[expr {$y1-8}] \
# 		[expr {$net::leftBorder +13}] \
# 		[expr {$y1+8}] \
# 		-fill "dark slate gray" -outline "white smoke" -tag line3dB

# 	.net.graphs.mag create text 	\
# 		[expr {$net::leftBorder - 10}] [expr {$y1-0}]	\
# 		-text $ampText	\
# 		-font {-size -11 -weight bold}	\
# 		-fill "cyan"	\
# 		-tag line3dB


# 		set freqText ""
# 		if {$net::minusNdB_frequency > 1E6} {
# 			set freqText [format "%3.3f" [expr $net::minusNdB_frequency/1E6]]
# 			append freqText "M"
# 		} elseif { $net::minusNdB_frequency > 1E3} {
# 			set freqText [format "%3.3f" [expr $net::minusNdB_frequency/1E3]]
# 			append freqText "k"
# 		} else {
# 			set freqText [format "%3.3f" $net::minusNdB_frequency]
# 		}
	
		
# 		# piece of code from above 
# 		set startDecade [expr round(floor($net::startValuePow))]	
# 		#Determine which decade the end frequency is in
# 		set endDecade [expr {floor(log10($net::endFrequency))}]

# 		if {[expr {abs($net::endValuePow-int($net::endValuePow))}] > 0} {
# 			set decadeSpan [expr {$endDecade-$startDecade+1}]
# 		} else {
# 			set decadeSpan [expr {$endDecade-$startDecade}]
# 		}
# 		set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
# 		set xCoord [expr {$::net::leftBorder+log($minus3dBfreq/(pow(10,floor($net::startValuePow))))/log(10)*$decadeWidth}]

# 		#set xCoord [lindex $net::xValues $findex]
# 		.net.graphs.mag create rect [expr {$xCoord - 28}] \
# 			[expr {$net::topBorder + $net::plotHeight + 18}] \
# 			[expr {$xCoord + 28}] \
# 			[expr {$net::topBorder + $net::plotHeight +3}] \
# 		-fill "dark slate gray" -outline "white smoke" -tag line3dB

# 		.net.graphs.mag create text	\
# 		$xCoord [expr {$net::topBorder + $net::plotHeight + 10}]	\
# 		-text $freqText	\
# 		-font {-size -11 -weight bold}	\
# 		-fill "cyan"	\
# 		-tag line3dB

# 		.net.graphs.mag create line	\
# 			$xCoord $y1 $xCoord [expr {$net::topBorder + $net::plotHeight}] \
# 		-fill "cyan"	\
# 		-tag line3dB 
# 		#-dash .

# 		}
# }

proc net::findResonantPeak {} {

	if {!$net::resonantEnable} {
		.net.graphs.mag delete resonantTag
		return
	}

	set y $net::yMag

	set length [llength $y]
	if {$length < 2} {return}
	
	.net.graphs.mag delete resonantTag

	set max [lindex $y 0]
	set maxIndex 0
	set currentIndex 0
	foreach magPoint $y {
		if {$magPoint > $max} {
			set maxIndex $currentIndex
			set max $magPoint
		}
		incr currentIndex
	}
	
	set peakMagnitude [format "%.3f" $max]
	append peakMagnitude "dB"
	
	set freqText [lindex $net::xFreq $maxIndex]
	#if {$peakFrequency > 1E6} {
	#	set freqText [format "%3.3f" [expr $peakFrequency/1E6]]
	#	append freqText "M"
	#} elseif { $peakFrequency > 1E3} {
	#	set freqText [format "%3.3f" [expr $peakFrequency/1E3]]
	#	append freqText "k"
	#} else {
	#	set freqText [format "%3.3f" $peakFrequency]
	#}
	#append freqText "Hz"
	
	set peakText "Peak\n$peakMagnitude\n$freqText"

	#Determine how many ticks to display
	set ticks [expr {($net::topTick-$net::botTick)/20}]
	set magMajorTick [expr {$net::plotHeight/$ticks}]
	
	#Position from the peak's measured frequency, not the stored xValues list (see plotMag)
	if {$maxIndex >= [llength $net::xFreq]} {return}
	set peakX [net::convertFrequencyToCoordinate [lindex $net::xFreq $maxIndex]]

	.net.graphs.mag create text 	\
		$peakX [expr {$net::topBorder+($net::topTick-$max)/20*($magMajorTick)-35}]	\
		-text $peakText	\
		-font {-size -12 -weight bold}	\
		-fill gold	\
		-anchor center	\
		-justify center	\
		-tag resonantTag

	.net.graphs.mag create line	\
		[expr {$peakX-10}] [expr {$net::topBorder+($net::topTick-$max)/20*($magMajorTick)-10}]	\
		$peakX [expr {$net::topBorder+($net::topTick-$max)/20*($magMajorTick)}]	\
		[expr {$peakX+10}] [expr {$net::topBorder+($net::topTick-$max)/20*($magMajorTick)-10}]	\
		-tag resonantTag	\
		-fill gold	\
		-width 2
	
}

proc net::moveGripper {x y} {

	#Pull the last x,y coordinates
	set prevX [lindex $net::gripperStart 0]
	set prevY [lindex $net::gripperStart 1]
	
	#Calculate the change in position of the gripper
	set deltaX [expr {$x-$prevX}]
	set deltaY [expr {$y-$prevY}]

	#Resize the graph area
	net::resizeDisplay [expr {$net::plotWidth+$deltaX}] [expr {$net::plotHeight+$deltaY}]
	
	#Store the current gripper position for next time
	set net::gripperStart [list $x $y]

}

# net::drawAxisLines
#
# The plots' left and top axis lines, drawn again whenever the plot size changes
proc net::drawAxisLines {} {
	variable myTicksMajorColor
	.net.graphs.mag delete axisLine
	.net.graphs.phase delete axisLine
	.net.graphs.mag create line	\
		$net::leftBorder [expr {$net::topBorder+$net::plotHeight}] $net::leftBorder $net::topBorder	\
		-fill $myTicksMajorColor -tag axisLine
	.net.graphs.phase create line	\
		$net::leftBorder $net::topBorder [expr {$net::leftBorder+$net::plotWidth}] $net::topBorder	\
		-fill $myTicksMajorColor -tag axisLine
	.net.graphs.phase create line	\
		$net::leftBorder $net::topBorder $net::leftBorder [expr {$net::topBorder+$net::plotHeight}]	\
		-fill $myTicksMajorColor -tag axisLine
}

proc net::resizeDisplay {w h} {
	variable yPlotStart
	variable yPlotEnd
	variable xPlotStart
	variable xPlotEnd
	variable xMid
	variable yMid
	
	#Save the new geometry
	set net::plotWidth $w
	set net::plotHeight $h
	
	#Make sure we don't make the graph too small
	if {$net::plotWidth < $net::minimumGraphWidth} {
		set net::plotWidth $net::minimumGraphWidth
	}
	if {$net::plotHeight < $net::minimumGraphHeight} {
		set net::plotHeight $net::minimumGraphHeight
	}
	
	#Make sure the display is square
	#if {$scope::yPlotHeight!=$scope::xPlotWidth} {
	#	set scope::xPlotWidth $scope::yPlotHeight
	#}

	#Resize the display
	.net.graphs.mag configure	\
		-width [expr {$net::plotWidth+$net::leftBorder+$net::rightBorder}]	\
		-height [expr {$net::plotHeight+$net::topBorder+$net::bottomBorder}]
		
	.net.graphs.phase configure	\
		-width [expr {$net::plotWidth+$net::leftBorder+$net::rightBorder}]	\
		-height [expr {$net::plotHeight+$net::topBorder+$net::bottomBorder}]
	
	#Redraw everything at the new size.  The curves are positioned from their frequencies
	#(net::convertFrequencyToCoordinate), so they follow the new size.
	net::drawAxisLines
	net::drawXScale
	net::update_xValues
	#Gain grid, measurement and peak marker, references, -NdB lines
	net::replotGain
	#Phase grid, measurement and references
	net::yScale phase
}

proc net::measureFrequency {} {

	set dataA [lindex $scope::scopeData 0]
	
	#Calculate the average value of the waveforms
	set averageA 0
	set i 0
	foreach datumA $dataA {
		set averageA [expr {$averageA+$datumA}]
		incr i
	}
	set averageA [expr {$averageA*1.0/$i}]
	
	set prevCompA 0
	set compOutA {}
	set upperThresholdA [expr {$averageA + 2}]
	set lowerThresholdA [expr {$averageA - 2}]
	set i 0
	set crossingsA {}
	foreach datumA $dataA {
		#Channel A Comparator
		if {($prevCompA == 0)} {
			if {$datumA > $upperThresholdA} {
				lappend compOutA 1
				set prevCompA 1
				lappend crossingsA $i
			} else {
				lappend compOutA 0
			}
		} else {
			if {$datumA < $lowerThresholdA} {
				lappend compOutA 0
				set prevCompA 0
			} else {
				lappend compOutA 1
			}
		}
		incr i
	}
	
	net::dbg "NET:      CROSSINGS LENGTH [llength $crossingsA]"
	
	#Compute the frequency and period for channel A
	if {[llength $crossingsA] >= 3} {
	
		#Strip off the first crossing as it is an artifact of the hysterisis
		set crossingsA [lrange $crossingsA 1 end]
	
		#Determine the average number of samples 
		#between  average crossings
		set betweenCrossingsA 0
		for {set i 1} {$i < [llength $crossingsA]} {incr i} {
			set betweenCrossingsA [expr {$betweenCrossingsA + [expr [lindex $crossingsA $i] - [lindex $crossingsA [expr $i-1]]]}]
		}
		set betweenCrossingsA [expr {$betweenCrossingsA*1.0/[expr {[llength $crossingsA]-1}]}]
		
		#Determine the amount of time represented by the
		#average  number of samples between average crossings
		set samplePeriod [timebase::getSamplingPeriod]
		set periodA [expr {$betweenCrossingsA*$samplePeriod}]
		set frequencyA [expr {1.0/$periodA}]
	} else {
		set frequencyA -1
	}
	
	return $frequencyA

}

# IS addition, function to save the parameters from the previous runs
proc net::saveSweepParameterSettings {} {

	#An unwritable bode.cfg must not stop the sweep from starting
	if {[catch {open bode.cfg w} fileId]} {
		puts "Unable to save bode.cfg: $fileId"
		return
	}
	puts $fileId $net::startFrequency
	puts $fileId $net::endFrequency
	puts $fileId $net::frequencyLogStep
	puts $fileId $net::frequencyLinStep
	puts $fileId $net::frequencyStepMode
	puts $fileId $net::maxAmplitude
	puts $fileId $net::scientificNotation
	puts $fileId $net::phaseOffset
	puts $fileId $net::resonantEnable
	puts $fileId $net::stepChoice
	puts $fileId $net::frequencyDecadePoints
	close $fileId
}

# IS addition, function to load the parameters from the previous runs
# net::cfgNumberIn
#
# True when value is a finite number from min to max (min itself excluded when openMin is set).
# "string is double" alone also accepts Inf and NaN.
proc net::cfgNumberIn {value min max {openMin 0}} {
	if {![string is double -strict $value] || !($value == $value)} {return 0}
	if {$openMin ? !($value > $min) : !($value >= $min)} {return 0}
	return [expr {$value <= $max}]
}

# net::loadSweepSettingsOnce
#
# Reads bode.cfg the first time the sweep settings are needed: on entering the network analyzer,
# and in Save/Load Settings.  Before, Save Settings before the analyzer had been opened wrote the
# built-in defaults (maximum amplitude 0 %), and loading that file made every sweep refuse to start.
proc net::loadSweepSettingsOnce {} {
	if {![info exists ::net::sweepSettingsLoaded]} {
		set ::net::sweepSettingsLoaded 1
		net::readSweepParameterSettings
	}
}

proc net::readSweepParameterSettings {} {

	#See if there are any saved preferences
	if [catch {open bode.cfg r} fileId] {
		puts "No custom bode.cfg preferences found."
	} else {
		if {([gets $fileId line] >= 0) && [string is double -strict $line] && ($line > 0)} {
			set net::startFrequency $line
			set net::startValuePow [expr {log10($net::startFrequency)}]
		}
		if {([gets $fileId line] >= 0) && [string is double -strict $line] && ($line > 0)} {
			#Not above what the device can measure (net::maxEndFrequency).  Not before a device is
			#connected (Save/Load Settings read this file too): the 200 kHz default limit then lowered
			#a stored 450 kHz for good.  Entering the analyzer applies the limit (net::toggleOpMode).
			if {($::deviceType ne "unknown") && ($line > [net::maxEndFrequency])} {
				set line [net::maxEndFrequency]
			}
			set net::endFrequency $line
			set net::endValuePow [expr {log10($net::endFrequency)}]
		}
		#The other settings are only taken when they are valid; otherwise the current value stays
		#(a non-numeric phase offset, for example, made every sweep point fail)
		if {[gets $fileId line] >= 0} {
			if {[net::cfgNumberIn $line {*}$net::logStepRange]} {
				set net::frequencyLogStep $line
			} else {
				puts "bode.cfg: logarithmic step \"$line\" not within [join $net::logStepRange -], $net::frequencyLogStep kept"
			}
		}
		if {[gets $fileId line] >= 0} {
			if {[net::cfgNumberIn $line {*}$net::linStepRange]} {
				set net::frequencyLinStep $line
			} else {
				puts "bode.cfg: linear step \"$line\" not within [join $net::linStepRange -] Hz, $net::frequencyLinStep kept"
			}
		}
		if {([gets $fileId line] >= 0) && ($line in {log linear})} {
			set net::frequencyStepMode $line
		}
		if {([gets $fileId line] >= 0) && [net::cfgNumberIn $line 0.0 100.0]} {
			set net::maxAmplitude $line
		}
		if {([gets $fileId line] >= 0) && ($line in {0 1})} {
			set net::scientificNotation $line
		}
		#One of the phase axis choices in the phase plot's right-click menu
		if {([gets $fileId line] >= 0) && ($line in {360 270 180 90 0})} {
			set net::phaseOffset $line
		}
		if {([gets $fileId line] >= 0) && ($line in {0 1})} {
			set net::resonantEnable $line
		}
		#Step option (Logarithmic / Per Decade / Linear); older bode.cfg files end before these lines
		if {([gets $fileId line] >= 0) && ($line in {log decade linear})} {
			set net::stepChoice $line
		}
		if {([gets $fileId line] >= 0) && [string is integer -strict $line] && ($line >= 2) && ($line <= 200)} {
			set net::frequencyDecadePoints $line
		}
		close $fileId
		net::checkFrequencyRange
		puts "Custom Bode preferences found."
	}
}

# IS addition, computation of the amplitudes and phases of the signals in channels A and B usign the FFT
# the result is exactly the same as in the case of the original DFT, with proper boundaries for the signal.
proc net::getAmplutudeUsingFFT {norm} {
	#Determine the number of samples
	set normLength [llength $norm]

	set average [calculateAverage $norm]
		
	## flattop windowing which is the best for estimation fo the amplitude
	set a0 1.0
	set a1 1.93
	set a2 1.29
	set a3 0.388
	set a4 0.028
	for {set n 0} {$n <= [expr {$normLength-1}]} {incr n} {
				set datum [lindex $norm $n]
				set val [expr { ($a0 - $a1*cos(2*$::pi*$n/($normLength-1)) 
				+ $a2*cos(4*$::pi*$n/($normLength-1)) 
				- $a3*cos(6*$::pi*$n/($normLength-1))  
				+ $a4*cos(8*$::pi*$n/($normLength-1)) )*($datum - $average)}]
				set norm [lreplace $norm $n $n $val]
	}
		
		
	#Determine the length of the FFT to the next higher power of 2
	set powTwo [expr {log10($normLength)/log10(2)}]
	set powTwo [expr {ceil($powTwo)}]
	set fftLength [expr {pow(2,$powTwo)}]
	set fftSamples $fftLength
	
	#Pad the data with zeros to ensure that we have a record length
	#that is a power of 2
	while {[llength $norm] < $fftLength} {lappend norm 0}
	
	#Crunch the numbers: FFT analysis
	set fft [::math::fourier::dft $norm]
	
	#Extract the spectrum data from the FFT data
	set spectrum {}
	set halfLength [expr {([llength $fft]/2)+1}]
	set amplitude 0
	set phase 0
	for {set index 0} {$index < $halfLength} {incr index} {
		#Read the complex number list from the FFT data
		set complex [lindex $fft $index]
		#Seperate the complex number into the real and complex parts
		set r [lindex $complex 0]
		set i [lindex $complex 1]
		#Compute the power sprectrum
		set temp  [expr {sqrt(($r*$r)+($i*$i))}]
		
		#Except for the DC value, we double the result
		if { $index > 0} {
			set temp [expr {$temp*2.0}]
			if {$temp > $amplitude} {
				set amplitude $temp
				set phase [expr {atan2($i,$r)/$net::pi*180.0}]
			}
		}
		lappend spectrum $temp
	}
	set out $amplitude
	lappend out $phase

	return $out
}

# IS addition, it was necessary to recompute xValues in order to plot Magnitude after changing the start and end frequencies
proc net::update_xValues {} {
	set net::xValues {}
	set freqLength [llength $net::xFreq]
	if {$freqLength < 1} {return}

	if {$net::frequencyStepMode == "log"} {
	
		#Determine which decade the start frequency is in
		set startDecade [net::axisStartDecade]
		
		#Determine which decade the end frequency is in
		set endDecade [expr {floor(log10($net::endFrequency))}]

		#Determine how many decades we are going to span
		#set decadeSpan [expr {$endDecade-$startDecade+1}]
		#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
		set decadeSpan [net::axisDecadeSpan]
		#puts "$startDecade $endDecade $decadeSpan"
		
		set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
				
		for {set i 0} {$i < $freqLength} {incr i} {
			#Calculate the corresponding x location for this frequency
			set temp [lindex $net::xFreq $i]
			set currentX [expr {$::net::leftBorder+log($temp/(pow(10,[net::axisStartDecade])))/log(10)*$decadeWidth}]
			lappend net::xValues [expr {round($currentX)}]
		}
	} else {
		#Linear Step Mode
		for {set i 0} {$i < $freqLength} {incr i} {
			set temp [lindex $net::xFreq $i]
			#Calculate the corresponding x-coordinate for this frequency
			set currentX [expr {$net::leftBorder+($temp-$net::startFrequency)/double($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
			lappend net::xValues $currentX
		}
	}
}

# IS additon , some help functions to convert frequency to the x-coordinate for linear and log scale 
proc net::convertFrequencyToCoordinate {freq} {
	set currentX -1
	if {$net::frequencyStepMode == "log"} {
	
		#Determine which decade the start frequency is in
		set startDecade [net::axisStartDecade]
		
		#Determine which decade the end frequency is in
		set endDecade [expr {floor(log10($net::endFrequency))}]

		#Determine how many decades we are going to span
		#set decadeSpan [expr {$endDecade-$startDecade+1}]
		#The axis ends exactly at the end frequency instead of rounding up to the next whole decade
		set decadeSpan [net::axisDecadeSpan]
		
		set decadeWidth [expr {$net::plotWidth/$decadeSpan}]
				
		#Calculate the corresponding x location for this frequency
		set currentX [expr {$::net::leftBorder+log($freq/(pow(10,[net::axisStartDecade])))/log(10)*$decadeWidth}]
	
	} else {
		#Linear Step Mode
			#Calculate the corresponding x-coordinate for this frequency
			set currentX [expr {$net::leftBorder+($freq-$net::startFrequency)/double($net::endFrequency-$net::startFrequency)*$net::plotWidth}]
	}
	return $currentX
}
