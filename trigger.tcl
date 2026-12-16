#File: trigger.tcl
#Syscomp CGM-101 Graphic User Interface
#Trigger Routines and Controls

#JG
#Copyright 2012 Syscomp Electronic Design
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

namespace eval trigger {

set triggerPath .

set canvasSize 75

set triggerSource A
set triggerSlope rising
set triggerMode Auto
set triggerModes {"Auto" "Normal" "Single-Shot" "External"}
set previousTriggerMode "None"

set preTriggerCount 0
set postTriggerCount 0

set triggerVoltage 0.0
set triggerSteps 512


set pulseWidth 50
set pulseUnit ms

set triggerOffsetALow 0
set triggerOffsetAHigh 0
set triggerOffsetBLow 0
set triggerOffsetBHigh 0

set saveOffsetProgress 0
}

proc trigger::buildControls {triggerPath} {
	
	set trigger::triggerPath $triggerPath
	
	#Make the frame pretty
	$triggerPath configure -relief groove -borderwidth 2
		
	#Create the heading text
	label $triggerPath.title	\
		-text "Trigger"	\
		-font {-weight bold -size -12}	\
		-relief raised	

	#Create a canvas to indicate the trigger settings
	canvas $triggerPath.display	\
		-width $trigger::canvasSize	\
		-height $trigger::canvasSize	\
		-background black
	#Draw a box
	$triggerPath.display create rectangle	\
		7 7	\
		 [expr {$trigger::canvasSize-1}]  [expr {$trigger::canvasSize-1}]	\
		 -dash {5 5} \
		 -fill ""	\
		 -outline "white smoke"	\
		 -width 2
	
	trigger::updateIndicator
	
	#Manual trigger button
	button $triggerPath.manualTrigger	\
		-text "Manual Trigger"	\
		-command trigger::manualTrigger
	
	#Trigger Mode
	label $triggerPath.modeTitle	\
		-text "Trigger Mode:"
	ttk::combobox $triggerPath.mode	\
		-justify center	\
		-textvariable trigger::triggerMode	\
		-values $trigger::triggerModes	\
		-state readonly	\
		-width 10
	#(readonly: text typed into the box became the trigger mode without reaching the device)
	bind $triggerPath.mode <<ComboboxSelected>> trigger::selectTriggerMode
	button $triggerPath.singleShotReset	\
		-text "Single-Shot Reset"	\
		-command {trigger::singleShotReset}	\
		-state disabled
		
	#Options Menu
	menubutton $triggerPath.options	\
		-text "Options"	\
		-menu $triggerPath.options.optionsMenu	\
		-relief raised
	menu $triggerPath.options.optionsMenu -tearoff 0
	#Trigger Source
	$triggerPath.options.optionsMenu add cascade	\
		-label "Trigger Source:"	\
		-menu $triggerPath.options.optionsMenu.sourceMenu
	menu $triggerPath.options.optionsMenu.sourceMenu -tearoff 0
	$triggerPath.options.optionsMenu.sourceMenu add radiobutton	\
		-label "Channel A"	\
		-variable trigger::triggerSource	\
		-value "A"	\
		-command trigger::updateTriggerControl
	$triggerPath.options.optionsMenu.sourceMenu add radiobutton	\
		-label "Channel B"	\
		-variable trigger::triggerSource	\
		-value "B"	\
		-command trigger::updateTriggerControl
	#Trigger Slope
	$triggerPath.options.optionsMenu add cascade	\
		-label "Trigger Slope:"	\
		-menu $triggerPath.options.optionsMenu.slopeMenu
	menu $triggerPath.options.optionsMenu.slopeMenu -tearoff 0
	$triggerPath.options.optionsMenu.slopeMenu add radiobutton	\
		-label "Rising (+)"	\
		-variable trigger::triggerSlope	\
		-value "rising"	\
		-command trigger::updateTriggerControl
	$triggerPath.options.optionsMenu.slopeMenu add radiobutton	\
		-label "Falling (-)"	\
		-variable trigger::triggerSlope	\
		-value "falling"	\
		-command trigger::updateTriggerControl


	#Quiet arming (trigger::updateQuietArming): only shown when the firmware has it
	checkbutton $triggerPath.quietArming	\
		-text "Quiet arming"	\
		-variable trigger::quietArming	\
		-command trigger::sendQuietArming

	grid $triggerPath.title -row 0 -column 0 -columnspan 2 -sticky we
	grid $triggerPath.display -row 1 -column 0 -columnspan 2
	grid $triggerPath.manualTrigger -row 2 -column 0 -columnspan 2
	grid $triggerPath.modeTitle -row 3 -column 0 -columnspan 2
	grid $triggerPath.mode -row 4 -column 0 -columnspan 2
	grid $triggerPath.singleShotReset -row 5 -column 0 -columnspan 2 -sticky we
	grid $triggerPath.options -row 6 -column 0 -columnspan 2 -sticky we

	trigger::updateQuietArming
}

# Quiet arming (CGM-101 with Firmware/Mini/Device1-boffin4.hex or later, feature word trigquiet)
#----------------------------------------------------------------------------------------------
# The firmware arms the trigger by writing the comparators' control registers.  boffin3's timing
# showed wrong-slope edges a fixed ~3.5 us after such a write, so a write probably disturbs the
# firing comparator: one source of wrong-slope triggers with a narrow hysteresis band (H 15 or
# less).  With quiet arming ('U'; 'V' off, the firmware's power-up state) both comparators stay set
# up and arming only clears a flag.  Measured (docs/CGM-101-firmware.md): it removes the wrong slope
# for fast signals (20 kHz at 20 us/div, H 10 and 15: 0-4 of 30 captures instead of about 25) but
# not for slow ones (1 kHz, 50 Hz), and at H 5 it helps nothing: there another source dominates,
# probably noise on the comparator thresholds (unconfirmed).  The display already moves a wrong-slope capture to the next right edge
# (display::triggerCrossing); quiet arming matters where the trigger point itself does, e.g. a
# single shot of a fast signal with a small hysteresis.  Off by default.
namespace eval trigger {
	variable quietArming 0
}

# Shows the tick box when the device's firmware has quiet arming, and sends its state (at every
# connect, from initializeCGR after the firmware query: a reconnected or power-cycled device has
# it off again)
proc trigger::updateQuietArming {} {
	set has [expr {($::deviceType eq "mini") && [usbSerial::firmwareHas trigquiet]}]
	if {[info exists trigger::triggerPath] && [winfo exists $trigger::triggerPath.quietArming]} {
		if {$has} {
			grid $trigger::triggerPath.quietArming -row 7 -column 0 -columnspan 2 -sticky w
		} else {
			grid remove $trigger::triggerPath.quietArming
		}
	}
	if {$has} {trigger::sendQuietArming}
}

proc trigger::sendQuietArming {} {
	#'U' and 'V' mean something else to other firmware (e.g. the SIG101's 'U')
	if {($::deviceType ne "mini") || ![usbSerial::firmwareHas trigquiet]} {return}
	sendCommand [expr {$trigger::quietArming ? "U" : "V"}]
	#boffin4/5 read the switch once in the fast-rate capture setup but again when the trigger arms and
	#fires, so a capture already waiting for its trigger would mix both ways: ticked, it never fires;
	#unticked, it fires unarmed.  A new request replaces that capture and sets up again with the new
	#setting.  Only at the fast rates (the slow ones read it once, when they arm), and only when a
	#capture is waiting (a request sent since the last reply; scope::pendingCaptures is often too
	#high), so a finished single shot stays on the screen.
	if {($usbSerial::serialStatus eq "Connected") && !([info exists ::cgrInitializing] && $::cgrInitializing)
			&& ($::opMode eq "CircuitGear") && ($timebase::timebaseMode eq "normal")
			&& ($scope::unstickPhase == 0) && ($scope::lastRequest > 0)
			&& ($scope::lastRequest >= $scope::lastCapture)
			&& ([timebase::getPrescaler] in {0 1 2 3 4 5})} {
		after cancel $scope::acquireId
		scope::acquireWaveform
	}
}

proc trigger::selectTriggerMode {} {
	variable triggerPath
	variable previousTriggerMode
	
	
	#Enable/Disable the single-shot button depending on the trigger mode; in scan / strip chart mode
	#the trigger controls stay disabled (timebase::adjustTimebase enables them again on leaving it)
	if {($trigger::triggerMode != "Single-Shot") || ($timebase::timebaseMode ne "normal")} {
		$triggerPath.singleShotReset configure -state disabled
	} else {
		$triggerPath.singleShotReset configure -state normal
	}
	
	#Enable/disable auto triggering in the hardware
	if {$trigger::triggerMode=="Auto"} {
		#Enable auto triggering
		sendCommand "R"
	} else {
		#Disable auto triggering
		sendCommand "r"
	}
	
	#Update internal/external
	trigger::updateTriggerControl
	
	#Start capturing if we've switched out of single-shot mode.  Not in scan / strip chart mode (Load
	#Settings or a reconnect get here): the request's B<rate> and c re-timed the device's strip
	#sampler (on the device: a 100 ms recording went on at 51 samples/s, its times 5x too long).
	#Leaving those modes requests a capture by itself (timebase::adjustTimebase).
	if {($previousTriggerMode == "Single-Shot") && ($timebase::timebaseMode eq "normal")} {
		scope::acquireWaveform
	}
	set previousTriggerMode $trigger::triggerMode
	
}

proc trigger::updateAutoTriggerPeriod {period} {

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set autoTriggerCount [expr {round(ceil($period/32E-6))}]
		if {$autoTriggerCount > 62500} {
			set autoTriggerCount 62500
		}
		if {$autoTriggerCount < 1000} {
			set autoTriggerCount 1000
		}	
	} else {
		set autoTriggerCount [expr {round(ceil(2047-$period/2.5E-3))}]
		if {$autoTriggerCount > 2000} {
			#Limit to 100ms
			set autoTriggerCount 2000
		}
		if {$autoTriggerCount < 0} {
			set autoTriggerCount 0
		}
	}
	
	if {[llength [info commands net::sweepQuiet]] == 0 || ![net::sweepQuiet]} {puts "* TRIGGER: Period is $period, autotrigger count sent with command 'a' is: $autoTriggerCount"}


	sendCommand "a $autoTriggerCount"

}

proc trigger::updateTriggerControl {} {

	#Rising on screen is falling at the input when the source channel is inverted
	set rising [expr {$trigger::triggerSlope eq "rising"}]
	if {[set vertical::invert[string toupper $trigger::triggerSource]]} {set rising [expr {!$rising}]}
	if {$rising} {
		sendCommand "+"
	} else {
		sendCommand "-"
	}
	
	if {$trigger::triggerSource == "A"} {
		sendCommand "S"
	} else {
		sendCommand "s"
	}
	
	if {$trigger::triggerSource == "A"} {
		set cursor::yStart $cursor::chAGndPos
		cursor::moveChAGnd $cursor::chAGndPos
		[display::getDisplayPath].display delete chAValue
	} else {
		set cursor::yStart $cursor::chBGndPos
		cursor::moveChBGnd $cursor::chBGndPos
		[display::getDisplayPath].display delete chBValue
	}
	
	trigger::updateIndicator
	
	#Internal/External Trigger
	if {$trigger::triggerMode== "External"} {
		sendCommand Q
	} else {
		sendCommand q
	}

	
}

proc trigger::manualTrigger {} {
	sendCommand "M"
}

proc trigger::updateIndicator {} {
	variable triggerSource
	variable triggerSlope
	variable triggerPath

	$triggerPath.display delete trigger
	
	#Draw the ground reference line
	$triggerPath.display create line	\
		4 [expr {$trigger::canvasSize/2.0}]\
		 [expr {$trigger::canvasSize-4}] [expr {$trigger::canvasSize/2.0}]	\
		 -fill green	\
		 -dash .	\
		 -tag trigger
		 
	if {$triggerSource=="A"} {
		set slopeColor $display::channelAColor
	} elseif {$triggerSource=="B"} {
		set slopeColor $display::channelBColor
	}
	
	#Draw the trigger source indicator
	if {$triggerSlope=="rising"} {
		$triggerPath.display create text	\
			[expr {$trigger::canvasSize*0.25}] [expr {$trigger::canvasSize*0.25}]	\
			-text $triggerSource	\
			-font {-weight bold -size -14}	\
			-fill $slopeColor	\
			-tag trigger
	} else {
		$triggerPath.display create text	\
			[expr {$trigger::canvasSize*0.75}] [expr {$trigger::canvasSize*0.25}]	\
			-text $triggerSource	\
			-font {-weight bold -size -14}	\
			-fill $slopeColor	\
			-tag trigger
	}
	
	#Draw the trigger slope indicator
	if {$triggerSlope == "rising"} {
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.1}] [expr {$trigger::canvasSize*0.8}]	\
			[expr {$trigger::canvasSize*0.25}] [expr {$trigger::canvasSize*0.8}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.25}] [expr {$trigger::canvasSize*0.8}] \
			[expr {$trigger::canvasSize*0.6}] [expr {$trigger::canvasSize*0.4}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2	\
			-arrow last
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.6}] [expr {$trigger::canvasSize*0.4}]	\
			[expr {$trigger::canvasSize*0.75}] [expr {$trigger::canvasSize*0.2}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.75}] [expr {$trigger::canvasSize*0.2}]	\
			[expr {$trigger::canvasSize*0.9}] [expr {$trigger::canvasSize*0.2}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2
	} else {
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.1}] [expr {$trigger::canvasSize*0.2}]	\
			[expr {$trigger::canvasSize*0.25}] [expr {$trigger::canvasSize*0.2}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.25}] [expr {$trigger::canvasSize*0.2}] \
			[expr {$trigger::canvasSize*0.6}] [expr {$trigger::canvasSize*0.6}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2	\
			-arrow last
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.6}] [expr {$trigger::canvasSize*0.6}]	\
			[expr {$trigger::canvasSize*0.75}] [expr {$trigger::canvasSize*0.8}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2
		$triggerPath.display create line	\
			[expr {$trigger::canvasSize*0.75}] [expr {$trigger::canvasSize*0.8}]	\
			[expr {$trigger::canvasSize*0.9}] [expr {$trigger::canvasSize*0.8}]	\
			-fill $slopeColor	\
			-tag trigger	\
			-width 2
	
	}
					
}

proc trigger::updateTriggerLevel {} {
	variable triggerSteps
	variable triggerVoltage

	#An inverted source channel is drawn upside down: the trigger cursor's voltage on screen is
	#the opposite voltage at the input, which is what the hardware compares against
	set level $triggerVoltage
	if {[set vertical::invert[string toupper $trigger::triggerSource]]} {set level [expr {-$level}]}

	#The trigger level and the ground markers are probe-tip volts; the hardware compares at the input
	set level [expr {$level/[set vertical::scopeProbe[string toupper $trigger::triggerSource]]}]
	set gndA [expr {$cursor::chAGndVoltage/$vertical::scopeProbeA}]
	set gndB [expr {$cursor::chBGndVoltage/$vertical::scopeProbeB}]

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set midScale 2047
		
		if {$trigger::triggerSource == "A"} {
			if {$vertical::attenA} {
				set offsetVoltage [expr {$midScale-round($gndA/($vertical::stepSizeAHigh/2.0))+$scope::offsetAHigh}]
				set triggerSteps [expr {-1*round($level/($vertical::stepSizeAHigh/2.0))}]
				set triggerOffset $trigger::triggerOffsetAHigh
			} else {
				set offsetVoltage [expr {$midScale-round($gndA/($vertical::stepSizeALow/2.0))+$scope::offsetALow}]
				set triggerSteps [expr {-1*round($level/($vertical::stepSizeALow/2.0))}]
				set triggerOffset $trigger::triggerOffsetALow
			}
		} else {
			if {$vertical::attenB} {
				set offsetVoltage [expr {$midScale-round($gndB/($vertical::stepSizeBHigh/2.0))+$scope::offsetBHigh}]
				set triggerSteps [expr {-1*round($level/($vertical::stepSizeBHigh/2.0))}]
				set triggerOffset $trigger::triggerOffsetBHigh
			} else {
				set offsetVoltage [expr {$midScale-round($gndB/($vertical::stepSizeBLow/2.0))+$scope::offsetBLow}]
				set triggerSteps [expr {-1*round($level/($vertical::stepSizeBLow/2.0))}]
				set triggerOffset $trigger::triggerOffsetBLow
			}
			
		}
	} else {
		set midScale 511
		set triggerOffset 0
		
		if {$trigger::triggerSource == "A"} {
			if {$vertical::attenA} {
				set offsetVoltage [expr {$midScale-round($gndA/($vertical::stepSizeAHigh))}]
				set triggerSteps [expr {round(-1*$level/($vertical::stepSizeAHigh))}]
			} else {
				set offsetVoltage [expr {$midScale-round($gndA/($vertical::stepSizeALow))}]
				set triggerSteps [expr {round(-1*$level/($vertical::stepSizeALow))}]
			}
		} else {
			if {$vertical::attenB} {
				set offsetVoltage [expr {$midScale-round($gndB/($vertical::stepSizeBHigh))}]
				set triggerSteps [expr {round(-1*$level/($vertical::stepSizeBHigh))}]
			} else {
				set offsetVoltage [expr {$midScale-round($gndB/($vertical::stepSizeBLow))}]
				set triggerSteps [expr {round(-1*$level/($vertical::stepSizeBLow))}]
			}
		}
	}
	
	

	set triggerSteps [expr {$offsetVoltage+$triggerSteps+$triggerOffset}]

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		if {$triggerSteps > 4095} {
			set triggerSteps 4095
		}
	} else {
		if {$triggerSteps > 1023} {
			set triggerSteps 1023
		}
	}
	
	if {$triggerSteps < 0} {
		set triggerSteps 0
	}

	sendCommand "T $triggerSteps"
	
	return
}

proc trigger::singleShotReset {} {

	set displayPath [display::getDisplayPath]
	
	$displayPath.display delete waveDataA
	$displayPath.display delete waveDataB
	
	scope::acquireWaveform
}

proc trigger::setPulseWidth {dummy} {


	if {$trigger::pulseUnit=="ms"} {
		set pulseLength [expr {$trigger::pulseWidth*1E-3}]
	} else {
		set pulseLength [expr {$trigger::pulseWidth*1E-6}]
	}
	
	if {$trigger::pulseWidth > 150E-3} {
		set $trigger::pulseWidth 150E-3
	}
	
	set pulseCount [expr {round(pow(2,24)-1-$pulseLength/10E-9)}]
	
	puts "pulse length $pulseLength pulse count $pulseCount"

	#Update the trigger pulse counter
	set byte2 [expr {round(floor($pulseCount/pow(2,16)))}]
	set temp [expr {$pulseCount%round(pow(2,16))}]
	set byte1 [expr {round(floor($temp/pow(2,8)))}]
	set byte0 [expr {$temp%round(pow(2,8))}]
	sendCommand "p $byte2 $byte1 $byte0"

}

proc trigger::updateHysteresis {} {

	#Get scaling values based on the trigger source
	if {$trigger::triggerSource == "A"} {
		set stepSize [vertical::getStepSize A]
		set boxSize [vertical::getBoxSize A]
	} else {
		set stepSize [vertical::getStepSize B]
		set boxSize [vertical::getBoxSize B]
	}

	#Upper trigger threshold
	set difference [expr {$cursor::trigPos-$cursor::trigUpperPos}]
	set numDiv [expr {$difference/(($display::yAxisEnd-$display::yAxisStart)/10.0)}]
	set voltage [expr {$numDiv*$boxSize}]
	set trigger::triggerHigh [expr {abs(round($voltage/($stepSize/2.0)))}]
	
	#Lower trigger threshold
	set difference [expr {$cursor::trigPos-$cursor::trigLowerPos}]
	set numDiv [expr {$difference/(($display::yAxisEnd-$display::yAxisStart)/10.0)}]
	set voltage [expr {$numDiv*$boxSize}]
	set trigger::triggerLow [expr {abs(round($voltage/($stepSize/2.0)))}]

	#CGM-101: at least minHysteresis (see CGRMINI.tcl; the cursors already stop there, this catches
	#rounding)
	if {($::deviceType eq "mini") && [info exists trigger::minHysteresis]} {
		set trigger::triggerHigh [expr {max($trigger::triggerHigh, $trigger::minHysteresis)}]
		set trigger::triggerLow [expr {max($trigger::triggerLow, $trigger::minHysteresis)}]
	}

	sendCommand "H $trigger::triggerLow $trigger::triggerHigh"

}

proc trigger::showOffsetCal {} {

	#Check to see if the window is already open
	if {![winfo exists .trigOffset]} {
		
		#Create a new dialog
		toplevel .trigOffset
		wm title .trigOffset "Trigger Offset Calibration"
		wm iconname .trigOffset "Trigger Offset"
		wm resizable .trigOffset 0 0
		
		#Frame to hold offset controls
		labelframe .trigOffset.controls	\
			-text "Trigger Offsets"	\
			-relief groove	\
			-borderwidth 2
			
		#Channel A High Range Offset Controls
		label .trigOffset.controls.titleAHigh	\
			-text "Channel A High"
		scale .trigOffset.controls.highA	\
			-from -300	\
			-to 300	\
			-length 150	\
			-resolution 1	\
			-showvalue 1	\
			-variable trigger::triggerOffsetAHigh	\
			-command {trigger::triggerOffsetScaleHandler}
			
		#Channel A Low Range Offset Controls
		label .trigOffset.controls.titleALow	\
			-text "Channel A Low"
		scale .trigOffset.controls.lowA	\
			-from -300	\
			-to 300	\
			-length 150	\
			-resolution 1	\
			-showvalue 1	\
			-variable trigger::triggerOffsetALow		\
			-command {trigger::triggerOffsetScaleHandler}
			
		#Channel A High Range Offset Controls
		label .trigOffset.controls.titleBHigh	\
			-text "Channel B High"
		scale .trigOffset.controls.highB	\
			-from -300	\
			-to 300	\
			-length 150	\
			-resolution 1	\
			-showvalue 1	\
			-variable trigger::triggerOffsetBHigh	\
			-command {trigger::triggerOffsetScaleHandler}
			
		#Channel A Low Range Offset Controls
		label .trigOffset.controls.titleBLow	\
			-text "Channel B Low"
		scale .trigOffset.controls.lowB	\
			-from -300	\
			-to 300	\
			-length 150	\
			-resolution 1	\
			-showvalue 1	\
			-variable trigger::triggerOffsetBLow		\
			-command {trigger::triggerOffsetScaleHandler}
			
		grid .trigOffset.controls.titleAHigh -row 0 -column 0
		grid .trigOffset.controls.highA -row 1 -column 0
		grid .trigOffset.controls.titleALow -row 0 -column 1
		grid .trigOffset.controls.lowA -row 1 -column 1
		grid .trigOffset.controls.titleBHigh -row 0 -column 2
		grid .trigOffset.controls.highB -row 1 -column 2
		grid .trigOffset.controls.titleBLow -row 0 -column 3
		grid .trigOffset.controls.lowB -row 1 -column 3
		
		#Button to save the values to the hardware
		button .trigOffset.saveCal	\
			-text "Save Calibration Values to Device"	\
			-command trigger::saveOffsets
			
		#Progress bar for saving values to the hardware
		set trigger::saveOffsetProgress 0
		ttk::progressbar .trigOffset.saveProgress	\
			-orient horizontal	\
			-length 200	\
			-mode determinate	\
			-maximum 8	\
			-variable trigger::saveOffsetProgress
		
		grid .trigOffset.controls -row 0 -column 0
		grid .trigOffset.saveCal -row 1 -column 0

	} else {
		wm deiconify .trigOffset
		raise .trigOffset
	}

}

proc trigger::saveOffsets {} {
	if {![usbSerial::requireConnection "the trigger offsets" .trigOffset]} {return}
	variable triggerOffsetAHigh
	variable triggerOffsetALow
	variable triggerOffsetBHigh
	variable triggerOffsetBLow
	
	#Replace the button with a progress bar while we save the values
	set trigger::saveOffsetProgress 0
	
	grid remove .trigOffset.saveCal
	grid .trigOffset.saveProgress -row 1 -column 0
	update
	
	#Convert the offset calibration values to 12-bit unsigned numbers
	set aHigh [expr {2047-$triggerOffsetAHigh}]
	set aLow [expr {2047-$triggerOffsetALow}]
	set bHigh [expr {2047-$triggerOffsetBHigh}]
	set bLow [expr {2047-$triggerOffsetBLow}]
	
	#Starting address in eeprom for the scope trigger offsets
	set address 64
	
	#Save the high trigger offset for Channel A
	update
	set byte1 [expr {round(floor($aHigh/pow(2,8)))}]
	set byte0 [expr {$aHigh%round(pow(2,8))}]
	sendCommand "E $address $byte1"
	after 100
	incr trigger::saveOffsetProgress
	update
	incr address
	sendCommand "E $address $byte0"
	after 100
	incr trigger::saveOffsetProgress
	
	#Save the low trigger offset for Channel A
	update
	set byte1 [expr {round(floor($aLow/pow(2,8)))}]
	set byte0 [expr {$aLow%round(pow(2,8))}]
	incr address
	sendCommand "E $address $byte1"
	after 100
	incr trigger::saveOffsetProgress
	update
	incr address
	sendCommand "E $address $byte0"
	after 100
	incr trigger::saveOffsetProgress
	
	#Save the high trigger offset for Channel B
	update
	set byte1 [expr {round(floor($bHigh/pow(2,8)))}]
	set byte0 [expr {$bHigh%round(pow(2,8))}]
	incr address
	sendCommand "E $address $byte1"
	after 100
	incr trigger::saveOffsetProgress
	update
	incr address
	sendCommand "E $address $byte0"
	after 100
	incr trigger::saveOffsetProgress
	
	#Save the low trigger offset for Channel B
	update
	set byte1 [expr {round(floor($bLow/pow(2,8)))}]
	set byte0 [expr {$bLow%round(pow(2,8))}]
	incr address
	sendCommand "E $address $byte1"
	after 100
	incr trigger::saveOffsetProgress
	update
	incr address
	sendCommand "E $address $byte0"
	after 100
	incr trigger::saveOffsetProgress

	#Restore the save button
	grid remove .trigOffset.saveProgress
	grid .trigOffset.saveCal -row 1 -column 0
	
	tk_messageBox	\
		-default ok	\
		-message "Offsets saved to device"	\
		-parent .trigOffset	\
		-title "Offsets Saved"	\
		-type ok
}

proc trigger::restoreOffsetCal {} {

	#Base address for trigger offsets in non-volatile memory
	set address 64
	
	#8 bytes: A high, A low, B high, B low offsets, high byte first.  All are read before any is
	#used, so a missed reply (cal::readEepromByte returns "") leaves the defaults untouched.
	set bytes {}
	for {set i 0} {$i < 8} {incr i} {
		set byte [cal::readEepromByte $address]
		if {$byte eq ""} {
			puts "Trigger offsets: no answer from the device, keeping the defaults"
			return
		}
		#Check to see if the value is blank (unprogrammed eeprom)
		if {($i == 0) && ($byte == 255)} {
			puts "No trigger offsets store in hardware"
			return
		}
		lappend bytes $byte
		incr address
	}
	lassign $bytes aHigh1 aHigh0 aLow1 aLow0 bHigh1 bHigh0 bLow1 bLow0
	set trigger::triggerOffsetAHigh [expr {2047-(256*$aHigh1+$aHigh0)}]
	set trigger::triggerOffsetALow  [expr {2047-(256*$aLow1+$aLow0)}]
	set trigger::triggerOffsetBHigh [expr {2047-(256*$bHigh1+$bHigh0)}]
	set trigger::triggerOffsetBLow  [expr {2047-(256*$bLow1+$bLow0)}]

	puts "Trigger offsets restored"

}

proc trigger::triggerOffsetScaleHandler {scaleValue} {
	
	
	trigger::updateTriggerLevel
}
