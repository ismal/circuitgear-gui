#File: vertical.tcl
#From Syscomp's CircuitGear 2.15 GUI (the original file had no header).
#Modified in 2026 by the contributors to https://github.com/ismal/circuitgear-gui
#(CircuitGear 2.16 BOFFIN mod); the changes are described in Changes.txt.


namespace eval vertical {

set verticalPath .

set canvasSize 75

set enableA 1
set enableB 1
set invertA 0
set invertB 0
set couplingA DC
set couplingB DC

set verticalValues {0.01 0.02 0.05 0.1 0.2 0.5 1 2 5}
set maxVerticalIndex [expr {[llength $verticalValues] - 1}]
set preampAValues {}
set preampBValues {}

set verticalIndexA 6
set verticalIndexB 6

set scopeProbeA 1.0
set scopeProbeB 1.0
#Probe factor the ground and trigger marker voltages currently refer to (see vertical::changeProbe)
set appliedProbeA 1.0
set appliedProbeB 1.0

set attenA 0
set attenB 0

set offsetA 0
set offsetB 0

#Images
set zoomInImage [image create photo -file "$::images/MagIn.gif"]
set zoomOutImage [image create photo -file "$::images/MagOut.gif"]

}

proc vertical::buildVertical {verticalPath channelName} {
	
	#Make the frame pretty
	$verticalPath configure -relief groove -borderwidth 2
		
	#Create a canvas to indicate the vertical sensitivity
	canvas $verticalPath.display	\
		-width $vertical::canvasSize	\
		-height $vertical::canvasSize	\
		-background black
	#Draw a box
	$verticalPath.display create rectangle	\
		7 7	\
		 [expr {$vertical::canvasSize-1}]  [expr {$vertical::canvasSize-1}]	\
		 -dash {5 5} \
		 -fill ""	\
		 -outline linen	\
		 -width 2
	variable "sensitivity$channelName" "1V/div"
	vertical::updateIndicator $verticalPath $channelName

	#Button to increase the vertical sensitivity
	button $verticalPath.zoomIn	\
		-image $vertical::zoomInImage	\
		-command "vertical::adjustVertical $verticalPath $channelName in"
		
	#Button to decrease the vertical sensitivity
	button $verticalPath.zoomOut	\
		-image $vertical::zoomOutImage	\
		-command "vertical::adjustVertical $verticalPath $channelName out"
	
	#Menu for Channel A Options
	menubutton $verticalPath.options	\
		-text "Options"	\
		-menu $verticalPath.options.optionsMenu	\
		-relief raised
	menu $verticalPath.options.optionsMenu -tearoff 0
	#Coupling Options
	$verticalPath.options.optionsMenu add radiobutton	\
		-label "Coupling: DC"	\
		-variable vertical::coupling$channelName	\
		-value "DC"	\
		-command "vertical::updateCoupling $verticalPath $channelName"
	$verticalPath.options.optionsMenu add radiobutton	\
		-label "Coupling: AC"	\
		-variable vertical::coupling$channelName	\
		-value "AC"	\
		-command "vertical::updateCoupling $verticalPath $channelName" 
	$verticalPath.options.optionsMenu add separator
	#Disable Trace
	set disableCommand "vertical::updateIndicator $verticalPath $channelName;"
	append disableCommand "cursor::reDrawCh$channelName"
	append disableCommand "GndCursor"
	$verticalPath.options.optionsMenu add check	\
		-label "Hide"	\
		-variable vertical::enable$channelName	\
		-onvalue 0	\
		-offvalue 1	\
		-command $disableCommand
	$verticalPath.options.optionsMenu add separator
	#Invert Trace
	$verticalPath.options.optionsMenu add check	\
		-label "Invert"	\
		-variable vertical::invert$channelName	\
		-onvalue 1	\
		-offvalue 0	\
		-command "vertical::updateIndicator $verticalPath $channelName; trigger::updateTriggerControl; trigger::updateTriggerLevel"
	#Select Probe
	menu $verticalPath.options.optionsMenu.probeMenu -tearoff 0
	$verticalPath.options.optionsMenu add cascade	\
		-label "Probe..."	\
		-menu $verticalPath.options.optionsMenu.probeMenu
	$verticalPath.options.optionsMenu.probeMenu add radiobutton	\
		-label "1X"	\
		-variable vertical::scopeProbe$channelName	\
		-value 1.0	\
		-command "vertical::changeProbe $verticalPath $channelName"
	$verticalPath.options.optionsMenu.probeMenu add radiobutton	\
		-label "10X"	\
		-variable vertical::scopeProbe$channelName	\
		-value 10.0	\
		-command "vertical::changeProbe $verticalPath $channelName"
	$verticalPath.options.optionsMenu.probeMenu add radiobutton	\
		-label "100X"	\
		-variable vertical::scopeProbe$channelName	\
		-value 100.0	\
		-command "vertical::changeProbe $verticalPath $channelName"

	#grid $verticalPath.title -row 0 -column 0 -columnspan 2 -sticky we
	grid $verticalPath.display -row 1 -column 0 -columnspan 2
	grid $verticalPath.zoomIn -row 2 -column 0
	grid $verticalPath.zoomOut -row 2 -column 1
	grid $verticalPath.options -row 3 -column 0 -columnspan 2 -sticky we

	
}

proc vertical::updateIndicator {verticalPath channelName} {
	variable verticalValues
	variable verticalIndexA
	variable verticalIndexB

	#Channel Specific Parameters
	switch $channelName {
		"A" {
			set channelColor $display::channelAColor
			if $vertical::enableA {
				set sensitivity [vertical::formatAmplitude [vertical::getBoxSize A]]
			} else {
				set sensitivity "Disabled"
			}
			if $vertical::invertA {
				set inverted 1
			} else {
				set inverted 0
			}
			if {$vertical::couplingA == "DC"} {
				set coupling DC
			} else {
				set coupling AC
			}
			set probe [format "%.0d" [expr {round($vertical::scopeProbeA)}]]
			append probe "X"
		} "B" {
			set channelColor $display::channelBColor
			if $vertical::enableB {
				set sensitivity [vertical::formatAmplitude [vertical::getBoxSize B]]
			} else {
				set sensitivity "Disabled"
			}
			if $vertical::invertB {
				set inverted 1
			} else {
				set inverted 0
			}
			if {$vertical::couplingB == "DC"} {
				set coupling DC
			} else {
				set coupling AC
			}
			set probe [format "%.0d" [expr {round($vertical::scopeProbeB)}]]
			append probe "X"
		}
	}
	
	$verticalPath.display delete sensitivity
	
	#Draw Arrows
	$verticalPath.display create line	\
		[expr {$vertical::canvasSize/2.0}] [expr {$vertical::canvasSize/2.0-10}]	\
		[expr {$vertical::canvasSize/2.0}] 4	\
		-width 2	\
		-arrow last	\
		-fill $channelColor	\
		-tag sensitivity
	$verticalPath.display create line	\
		[expr {$vertical::canvasSize/2.0}] [expr {$vertical::canvasSize/2.0+10}]	\
		[expr {$vertical::canvasSize/2.0}] [expr {$vertical::canvasSize-1}]	\
		-width 2	\
		-arrow last	\
		-fill $channelColor	\
		-tag sensitivity
	
	#Update the Sensitivity
	$verticalPath.display create text	\
		[expr {$vertical::canvasSize/2.0}] [expr {$vertical::canvasSize/2.0}]	\
		-anchor center	\
		-text $sensitivity	\
		-fill $channelColor	\
		-font {-weight bold -size -12}	\
		-tag sensitivity
		
	#Update the inverted symbol
	$verticalPath.display delete invertedSymbol
	if $inverted {
		$verticalPath.display create oval	\
			[expr {$vertical::canvasSize/2.0+10}] [expr {$vertical::canvasSize/2.0+10}]	\
			[expr {$vertical::canvasSize/2.0+30}] [expr {$vertical::canvasSize/2.0+30}]	\
			-fill yellow	\
			-outline black	\
			-width 2	\
			-tag invertedSymbol
		$verticalPath.display create text	\
			[expr {$vertical::canvasSize/2.0+20}] [expr {$vertical::canvasSize/2.0+20}]	\
			-anchor center	\
			-fill black	\
			-text "I"	\
			-font {-weight bold -size -12}	\
			-tag invertedSymbol
	}
	
	#Update the AC/DC symbol
	$verticalPath.display delete couplingSymbol
	$verticalPath.display create text	\
		[expr {$vertical::canvasSize/2.0+20}] [expr {$vertical::canvasSize/2.0-20}]	\
		-anchor center	\
		-fill linen	\
		-text $coupling	\
		-font {-weight bold -size -12}	\
		-tag couplingSymbol
		
	#Update the probe indicator
	$verticalPath.display delete probeSymbol
	$verticalPath.display create text	\
		[expr {$vertical::canvasSize/2.0-20}] [expr {$vertical::canvasSize/2.0-20}]	\
		-anchor center	\
		-fill linen	\
		-text $probe	\
		-font {-weight bold -size -10}	\
		-tag probeSymbol
	
}

# vertical::changeProbe
#
# Called after a channel's probe factor (scopeProbeA/B) has changed.  The ground and trigger
# marker voltages are probe-tip volts: scale them with the probe so the markers stay where they
# are on screen and the hardware shift and trigger level stay the same, then redraw.
proc vertical::changeProbe {verticalPath channelName} {
	set ch [string toupper $channelName]
	set ratio [expr {[set vertical::scopeProbe$ch]/double([set vertical::appliedProbe$ch])}]
	set vertical::appliedProbe$ch [set vertical::scopeProbe$ch]
	set cursor::ch${ch}GndVoltage [expr {[set cursor::ch${ch}GndVoltage]*$ratio}]
	if {[string toupper $trigger::triggerSource] eq $ch} {
		set trigger::triggerVoltage [expr {$trigger::triggerVoltage*$ratio}]
		set cursor::triggerVoltage [expr {$cursor::triggerVoltage*$ratio}]
	}
	vertical::updateIndicator $verticalPath $ch
	cursor::reDrawCh${ch}GndCursor
	cursor::reDrawTriggerCursor
	if {$cursor::hysteresisCursorEnable} {cursor::reDrawHysteresisCursors}
	vertical::updateShift $ch [set cursor::ch${ch}GndVoltage]
	trigger::updateTriggerLevel
	cursor::measureVoltageCursors
}

proc vertical::formatAmplitude {amp} {

	if {$amp < 1} {
		set temp [format "%.0f" [expr {$amp*1.0/0.001}]]
		return "$temp mV"
	} else {
		set temp [format "%.1f" $amp]
		return "$amp V"
	}
}

proc vertical::adjustVertical {verticalPath channelName dir} {
	variable verticalIndexA
	variable verticalIndexB

	switch $dir {
		"in" {
			if {$channelName=="A"} {
				set verticalIndexA [expr {$verticalIndexA-1}]
				if {$verticalIndexA <0} {set verticalIndexA 0}
			} elseif {$channelName=="B"} {
				set verticalIndexB [expr {$verticalIndexB-1}]
				if {$verticalIndexB <0} {set verticalIndexB 0}
			}
		} "out" {
			if {$channelName=="A"} {
				incr verticalIndexA
				if {$verticalIndexA > [expr [llength $vertical::verticalValues]-1]} {
					set verticalIndexA [expr [llength $vertical::verticalValues]-1]
				}
			} elseif {$channelName=="B"} {
				incr verticalIndexB
				if {$verticalIndexB > [expr [llength $vertical::verticalValues]-1]} {
					set verticalIndexB [expr [llength $vertical::verticalValues]-1]
				}
			}
		}
	}

	vertical::updateIndicator $verticalPath $channelName
	vertical::updateVertical
	
	#Update the shift voltage
	if {$channelName=="A"} {
		#set temp [lindex $calibrate::channelAOffsets $verticalIndexA]
		set cursor::yStart $cursor::chAGndPos
		cursor::moveChAGnd $cursor::chAGndPos
		[display::getDisplayPath].display delete chAValue
	} else {
		#set temp [lindex $calibrate::channelBOffsets $verticalIndexB]
		set cursor::yStart $cursor::chBGndPos
		cursor::moveChBGnd $cursor::chBGndPos
		[display::getDisplayPath].display delete chBValue
	}
	
	cursor::measureVoltageCursors
}

proc vertical::getBoxSize {channelName} {

	if {($channelName=="a")||($channelName=="A")} {
		return [expr {$vertical::scopeProbeA*[lindex $vertical::verticalValues $vertical::verticalIndexA]}]
	} else {
		return [expr {$vertical::scopeProbeB*[lindex $vertical::verticalValues $vertical::verticalIndexB]}]
	}
}

# vertical::getStepSize
#
# Volts per A/D step at the probe tip: the probe divides the signal before it reaches the input.
# Code that talks to the hardware (shift, trigger level, calibration) uses the bare stepSize values.
proc vertical::getStepSize {channel} {
	variable attenA
	variable attenB

	switch $channel {
		"A" {
			if {$attenA} {
				set step $vertical::stepSizeAHigh
			} else {
				set step $vertical::stepSizeALow
			}
		} "B" {
			if {$attenB} {
				set step $vertical::stepSizeBHigh
			} else {
				set step $vertical::stepSizeBLow
			}
		}
		default {return}
	}
	return [expr {$step * [set vertical::scopeProbe$channel]}]
}

# vertical::conversionSnapshot
#
# Everything needed to turn a channel's samples into input voltages: mid-scale sample, volts per
# step, ground marker voltage and the Invert option.  The export keeps the snapshot of each capture.
proc vertical::conversionSnapshot {channel} {
	set ch [string toupper $channel]
	set mid [expr {(($::deviceType eq "mini") || ($::deviceType eq "sig")) ? 1023 : 511}]
	return [list $mid [getStepSize $ch] [set cursor::ch${ch}GndVoltage] [set vertical::invert$ch]]
}

# vertical::snapshotVoltage
#
# Input voltage of a sample: measured from the channel's ground (the hardware shifts the signal by
# the ground marker voltage, see vertical::updateShift), with Invert applied
proc vertical::snapshotVoltage {sample snapshot} {
	lassign $snapshot mid step gnd invert
	set voltage [expr {($mid-$sample)*$step - $gnd}]
	if {$invert} {set voltage [expr {-$voltage}]}
	return $voltage
}

# vertical::convertSampleVoltage
#
# Input voltage of a sample with the current settings.  Used by the measurements, math, FFT,
# network analyzer and export; drawing uses vertical::sampleScreenVoltage.
proc vertical::convertSampleVoltage {sample channel} {
	return [snapshotVoltage $sample [conversionSnapshot $channel]]
}

# vertical::sampleScreenVoltage
#
# Where a sample is drawn, in volts from the centre of the screen: input voltage plus the ground
# marker.  Inverting therefore mirrors the trace about its ground marker, not the screen centre.
proc vertical::sampleScreenVoltage {sample channel} {
	set ch [string toupper $channel]
	return [expr {[set cursor::ch${ch}GndVoltage] + [convertSampleVoltage $sample $ch]}]
}

# vertical::sampleVoltages
#
# Input voltages of a list of samples (vertical::convertSampleVoltage of each), converted with one
# snapshot of the settings instead of looking them up again for every sample
proc vertical::sampleVoltages {samples channel} {
	return [snapshotVoltages $samples [conversionSnapshot $channel]]
}

# vertical::snapshotVoltages
#
# Input voltages of a list of samples, converted with a snapshot (vertical::conversionSnapshot)
proc vertical::snapshotVoltages {samples snapshot} {
	lassign $snapshot mid step gnd invert
	set sign [expr {$invert ? -1 : 1}]
	return [lmap sample $samples {expr {$sign*(($mid-$sample)*$step - $gnd)}}]
}

# vertical::screenVoltages
#
# Where a list of samples is drawn (vertical::sampleScreenVoltage of each)
proc vertical::screenVoltages {samples channel} {
	set gnd [set cursor::ch[string toupper $channel]GndVoltage]
	return [lmap voltage [sampleVoltages $samples $channel] {expr {$gnd + $voltage}}]
}

# vertical::voltageToSample
#
# Sample value for an input voltage (inverse of vertical::convertSampleVoltage)
proc vertical::voltageToSample {voltage channel} {
	lassign [conversionSnapshot $channel] mid step gnd invert
	if {$invert} {set voltage [expr {-$voltage}]}
	return [expr {$mid - ($voltage + $gnd)/$step}]
}

proc vertical::updateShift {channel voltage} {
	variable attenA
	variable attenB
	
	#The ground marker voltage is at the probe tip; the hardware shifts the signal at the input
	set voltage [expr {$voltage/[set vertical::scopeProbe[string toupper $channel]]}]
	
	#Convert the voltage to D/A value
	if {($channel == "A") || ($channel == "a")} {
		if {($::deviceType=="mini")||($::deviceType=="sig")} {
			if {$attenA} {
				set shiftNum [expr {2047-round($voltage/($vertical::stepSizeAHigh/2.0))+$scope::offsetAHigh}]
			} else {
				set shiftNum [expr {2047-round($voltage/($vertical::stepSizeALow/2.0))+$scope::offsetALow}]
			}
		} else {
			if {$attenA} {
				set shiftNum [expr {2047+round($vertical::shiftStepAHigh*$voltage)+$scope::offsetAHigh}]
			} else {
				set shiftNum [expr {2047+round($vertical::shiftStepALow*$voltage)+$scope::offsetALow}]
			}
		}
		if {$shiftNum < 0} {set shiftNum 0}
		if {$shiftNum > 4095} {set shiftNum 4095}
		sendCommand "o A $shiftNum"
		
	} else {
		if {($::deviceType=="mini")||($::deviceType=="sig")} {
			if {$attenB} {
				set shiftNum [expr {2047-round($voltage/($vertical::stepSizeBHigh/2.0))+$scope::offsetBHigh}]
			} else {
				set shiftNum [expr {2047-round($voltage/($vertical::stepSizeBLow/2.0))+$scope::offsetBLow}]
			}
		} else {
			if {$attenB} {
				set shiftNum [expr {2047+round($vertical::shiftStepBHigh*$voltage)+$scope::offsetBHigh}]
			} else {
				set shiftNum [expr {2047+round($vertical::shiftStepBLow*$voltage)+$scope::offsetBLow}]
			}
		}
		
		if {$shiftNum < 0} {set shiftNum 0}
		if {$shiftNum > 4095} {set shiftNum 4095}
		sendCommand "o B $shiftNum"
	}

	display::outOfDate
	
}

proc vertical::updateCoupling {verticalPath channel} {

	if {$channel == "A"} {
		if {$vertical::couplingA == "DC"} {
			sendCommand "D A"
		} else {
			sendCommand "A A"
		}
		updateIndicator $verticalPath A
	} else {
		if {$vertical::couplingB == "DC"} {
			sendCommand "D B"
		} else {
			sendCommand "A B"
		}
		updateIndicator $verticalPath B
	}

	display::outOfDate

}

proc vertical::updateVertical {} {
	variable attenA
	variable attenB

	if {($::deviceType=="mini") || ($::deviceType=="sig")} {
		set threshold 4
	} else {
		set threshold 5
	}
	
	#Channel A Attenuator
	if {$vertical::verticalIndexA <= $threshold} {
		sendCommand "P a"
		set attenA 0
	} else {
		sendCommand "P A"
		set attenA 1
	}
	
	#Channel B Attenuator
	if {$vertical::verticalIndexB <= $threshold} {
		sendCommand "P b"
		set attenB 0
	} else {
		sendCommand "P B"
		set attenB 1
	}
	
	display::outOfDate
	
}

proc vertical::selectCustomProbe {channelName} {

	set newProbe [Dialog_Prompt newP "Enter probe type (e.g. 5.0):"]
	
	if {$newProbe == ""} {return}
	
	if {[string is double -strict $newProbe]} {
		if {$newProbe > 0} {
			set vertical::scopeProbe$channelName $newProbe
			vertical::changeProbe .scope.vertical$channelName $channelName
		} else {
			tk_messageBox	\
				-title "Invalid Probe Type"	\
				-default ok	\
				-message "Probe setting must be a positive number."	\
				-type ok	\
				-icon warning
		}
	} else {
		tk_messageBox	\
			-title "Invalid Probe Type"	\
			-default ok	\
			-message "Probe setting must be a positive number."
			-type ok	\
			-icon warning
	}
	
	
}



			