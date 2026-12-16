#File: waveform.tcl
#From Syscomp's CircuitGear 2.15 GUI (the original file had no header).
#Modified in 2026 by the contributors to https://github.com/ismal/circuitgear-gui
#(CircuitGear 2.16 BOFFIN mod); the changes are described in Changes.txt.


package provide waveform 1.0
package require Img

namespace eval wave {

#---=== Waveform Global Variables ===---
set sliderRange 310
set ampSliderLength 335
set defaultFrequency 1000.0
set frequencyDisplay $defaultFrequency
set waveFrequency $defaultFrequency
set waveFile "sine.dat"
set minFrequencyLimit 0.2
set maxFrequencyLimit 200000
set minFrequency 0.2
set maxFrequency 200000
set ddsResolution 0.2119
set zeroOffset 0
set offsetRaw 2048
set frequencyCalibration 1.0
set waveTriggerMode "normal"
set waveOutputMode "continuous"
set triggerSource "manual"
set onCycles 1
set offCycles 2
set repeatCycles 3

#Waveform Images:
set freqImage [image create photo -file "$images/freqImage.gif"]
set ampImage [image create photo -file "$images/ampImage.gif"]
set offImage [image create photo -file "$images/offImage.gif"]

#---=== Export Public Procedures ===---
namespace export buildWave
namespace export setWavePath
namespace export getWavePath

set currentWaveform "sine"
set currentWaveformArray {}

}

#---=== Procedures ===---

proc wave::initWave {} {
	
	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set wave::minFrequencyLimit 0.2
		#The CGM-101's generator works beyond 200 kHz, with a falling amplitude (generator and scope
		#input together, measured at 1 MS/s: -3 dB at 200 kHz, -7.7 dB at 400 kHz, -8.8 dB at
		#450 kHz).  The scope samples at most 1 MS/s, so it shows signals above 500 kHz aliased.
		#The slider still ends at 200 kHz; a higher frequency or slider maximum can be typed in.
		set wave::maxFrequencyLimit [expr {($::deviceType=="mini") ? 1000000 : 200000}]
		set wave::minFrequency 0.2
		set wave::maxFrequency 200000
		set wave::ddsResolution 0.2119
	} elseif {$::deviceType == "mk2"} {
		set wave::minFrequencyLimit 0.1
		set wave::maxFrequencyLimit 10000000
		set wave::minFrequency 0.1
		set wave::maxFrequency 10000000
		set wave::ddsResolution 0.04656613
	}
}

proc ::wave::setWavePath {wavePath} {
	variable wave
	
	#Frame for Waveform Generator Controls
	labelframe $wavePath.frame	\
		-relief groove	\
		-borderwidth 2	\
		-text "Waveform Generator"	\
		-font {-weight bold -size -12}
	pack $wavePath.frame
	
	set wave(path) $wavePath.frame
}

proc ::wave::getWavePath {} {
	variable wave
	
	return $wave(path)
}

proc ::wave::buildWave {} {

	set wavePath [getWavePath]
	
	#Waveform frequency controls
	frame $wavePath.freq	\
		-relief groove	\
		-borderwidth 2
		
	scale $wavePath.freq.freqSlider	\
		-from $::wave::sliderRange	\
		-to 1		\
		-variable ::wave::frequencyPosition	\
		-orient vertical	\
		-tickinterval 0	\
		-resolution 1	\
		-showvalue 0	\
		-length $::wave::sliderRange	\
		-command ::wave::adjustFrequency
		
	label $wavePath.freq.title	\
		-image $::wave::freqImage

	button $wavePath.freq.topValue	\
		-textvariable ::wave::maxFrequency	\
		-width 8	\
		-command {::wave::setMaxFrequency}
		
	button $wavePath.freq.bottomValue	\
		-textvariable ::wave::minFrequency	\
		-width 8	\
		-command {::wave::setMinFrequency}

	grid $wavePath.freq.title -row 0 -column 0 -sticky n
	grid $wavePath.freq.topValue -row 1 -column 0
	grid $wavePath.freq.freqSlider -row 2 -column 0
	grid $wavePath.freq.bottomValue -row 3 -column 0
	
	#Waveform Amplitude Controls
	frame $wavePath.amp	\
		-relief groove	\
		-borderwidth 2
		
	scale $wavePath.amp.ampSlider	\
		-from 100		\
		-to 0			\
		-variable ::wave::amplitude	\
		-orient vertical	\
		-showvalue 1	\
		-length $wave::ampSliderLength	\
		-tickinterval 10	\
		-resolution 1	\
		-command ::wave::adjustAmplitude
		
	label $wavePath.amp.title	\
		-image $::wave::ampImage
		
	button $wavePath.amp.ampValue	\
		-textvariable wave::amplitude	\
		-width 8	\
		-command wave::setAmplitude
		
	grid $wavePath.amp.title -row 0 -column 0 -sticky n
	grid $wavePath.amp.ampValue -row 1 -column 0 -sticky n
	grid $wavePath.amp.ampSlider -row 2 -column 0 -sticky n
		
	#Waveform Offset Controls
	frame $wavePath.off	\
		-relief groove	\
		-borderwidth 2
		
	scale $wavePath.off.offSlider	\
		-from 3.0	\
		-to -3.0	\
		-variable wave::offset	\
		-orient vertical	\
		-showvalue 1	\
		-length $wave::ampSliderLength	\
		-tickinterval 0.5	\
		-resolution 0.001	\
		-command wave::adjustOffset
		
	label $wavePath.off.title	\
		-image $wave::offImage
		
	button $wavePath.off.offValue	\
		-textvariable wave::offset	\
		-width 8	\
		-command wave::setOffset

	grid $wavePath.off.title -row 0 -column 0 -sticky n
	grid $wavePath.off.offValue -row 1 -column 0 -sticky n
	grid $wavePath.off.offSlider -row 2 -column 0 -sticky n

	#Waveform selection controls
	frame $wavePath.wave	\
		-relief groove	\
		-borderwidth 2

	canvas $wavePath.wave.waveDisplay	\
		-width 100	\
		-height 100	\
		-background black	\
		-borderwidth 2
		
	button $wavePath.wave.freqDisplay	\
		-relief sunken	\
		-borderwidth 3	\
		-textvariable ::wave::frequencyDisplay	\
		-font {-weight bold -size -14}	\
		-width 10	\
		-background black	\
		-foreground red	\
		-command {::wave::setFrequency}
		
	button $wavePath.wave.sine	\
		-text "Sine"		\
		-command {
			sendCommand "WW0";
			sendCommand "WR";
			set wave::currentWaveform "sine"
		}
		
	button $wavePath.wave.square	\
		-text "Square"	\
		-command {
			sendCommand "WW1";
			sendCommand "WR";
			set wave::currentWaveform "square"
		}
		
	button $wavePath.wave.triangle	\
		-text "Triangle"	\
		-command {
			sendCommand "WW2";
			sendCommand "WR";
			set wave::currentWaveform "triangle"
		}
		
	button $wavePath.wave.sawtooth	\
		-text "Sawtooth"	\
		-command {
			sendCommand "WW3";
			sendCommand "WR";
			set wave::currentWaveform "sawtooth"
		}
	
	button $wavePath.wave.noise	\
		-text "Noise"	\
		-command {
			if {($::deviceType=="mini")||($::deviceType=="sig")} {
				#Only label the display "Noise" when the noise waveform was actually sent
				set sent [wave::programWaveform [file join $wave::programDir "Example Waveforms" Mini random.dat]]
			} elseif {$::deviceType =="mk2"} {
				sendCommand "WW5"
				set sent 1
			} else {
				set sent 0
			}
			if {$sent} {
				[wave::getWavePath].wave.waveDisplay delete waveDisplayData
				[wave::getWavePath].wave.waveDisplay create text	\
					50 50	\
					-fill red	\
					-anchor c	\
					-text "Noise"	\
					-tag waveDisplayData
			}
		}

	button $wavePath.wave.custom	\
		-text "Stored Custom"	\
		-command {sendCommand "WW4";sendCommand "WR";set wave::currentWaveform "stored"}
		
	button $wavePath.wave.loadCustom	\
		-text "Load Custom"	\
		-command {::wave::openWaveform}
		
	button $wavePath.wave.saveCustom	\
		-text "Save Custom"	\
		-command {
			#Only report success when there is a device to save to
			if {[usbSerial::requireConnection "the waveform"]} {
				sendCommand "WX"
				tk_messageBox	\
					-title "User Waveform"	\
					-default ok		\
					-message "The current user waveform has been saved to the device memory."	\
					-type ok			\
					-icon info
			}
			}

	button $wavePath.wave.precise	\
		-text "Precise Sine..."	\
		-command {::wave::preciseSine}


	grid $wavePath.wave.waveDisplay -row 0 -column 0
	grid $wavePath.wave.freqDisplay -row 1 -column 0
	grid $wavePath.wave.sine -row 2 -column 0 -sticky we
	grid $wavePath.wave.square -row 3 -column 0 -sticky we
	grid $wavePath.wave.triangle -row 4 -column 0 -sticky we
	grid $wavePath.wave.sawtooth -row 5 -column 0 -sticky we
	grid $wavePath.wave.noise	-row 6 -column 0 -sticky we
	grid $wavePath.wave.custom -row 7 -column 0 -sticky we
	grid $wavePath.wave.loadCustom -row 8 -column 0 -sticky we
	grid $wavePath.wave.saveCustom -row 9 -column 0 -sticky we
	grid $wavePath.wave.precise -row 10 -column 0 -sticky we

	#Sweep controls 
	frame $wavePath.sweep	\
		-relief groove	\
		-borderwidth 2
		
	label $wavePath.sweep.modeTitle	\
		-text "Sweep Mode:"
		
	radiobutton $wavePath.sweep.logMode	\
		-text "Logarithmic"	\
		-value log	\
		-variable ::wave::sliderMode
		
	#Select Logarithmic Mode by Default
	$wavePath.sweep.logMode select
		
	radiobutton $wavePath.sweep.linMode	\
		-text "Linear"	\
		-value linear	\
		-variable ::wave::sliderMode
		
	grid $wavePath.sweep.modeTitle -row 0 -column 0 -sticky nw
	grid $wavePath.sweep.logMode -row 1 -column 0 -sticky nw
	grid $wavePath.sweep.linMode -row 2 -column 0 -sticky nw

	#Waveform Generator Controls
	grid $wavePath.amp -row 0 -column 0 -sticky n -rowspan 2 -padx 5
	grid $wavePath.off -row 0 -column 1 -sticky n -rowspan 2 -padx 5
	grid $wavePath.freq -row 0 -column 2 -rowspan 2 -padx 5
	grid $wavePath.wave -row 0 -column 3 -sticky n -padx 5
	grid $wavePath.sweep -row 1 -column 3 -sticky n -padx 5
	
	

}

# Adjust Waveform Generator Frequency
#--------------------------------------------
# This procedure is a service routine for the waveform generator frequency
# slider control.  It converts the slider position into a frequency, calls the
# procedure to the hardware, and updates the frequency display.
proc ::wave::adjustFrequency {sliderArg} {
	variable minFrequency
	variable maxFrequency
	variable sliderRange
	variable frequencyDisplay
	variable sliderMode
	variable waveFrequency
	
	#Bail out if the device has not been initialized yet
	if {$::deviceType=="unknown"} {return}
	
	if {$sliderMode == "log"} {
		#Logarithmic interpretation of slider position
		set logMin [expr {log10($minFrequency)}]
		set logMax [expr {log10($maxFrequency)}]
		set b $logMin
		set m [expr {($logMax-$logMin)/($sliderRange-1)}]
		set y [expr {$m*($sliderArg-1)+$b}]
		set frequency [expr {pow(10,$y)}]
		
	} else {
		#Linear interpretation of slider position
		set b $minFrequency
		set m [expr {($maxFrequency-$minFrequency)/($sliderRange-1)}]
		set y [expr {$m*($sliderArg-1)+$b}]
		set frequency $y
	}
	
	#Round to the nearest tenth of a hertz
	set waveFrequency [format "%.1f" $frequency]
	
	#Update the hardware with the new frequency
	::wave::sendFrequency $waveFrequency
	
	#Update the frequency display
	set frequencyDisplay "$waveFrequency Hz"
	
}

# Send Frequency Setting to Hardware
#-------------------------------------------
# This procedure accepts a frequency value, converts it to a four byte number,
# and sends it to the hardware.
proc ::wave::sendFrequency {freq} {
	variable ddsResolution
	variable frequencyCalibration
	
	#Calculate the phase integer
	set freqOutput [expr {round($freq*$frequencyCalibration/$ddsResolution)}]
	#The word last sent (wave::setFreqCalibration keeps a power of two)
	set ::wave::lastWord $freqOutput

	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set byte2 [expr {round(floor($freqOutput/pow(2,16)))}]
		set freqOutput [expr {$freqOutput%round(pow(2,16))}]
		
		set byte1 [expr {round(floor($freqOutput/pow(2,8)))}]
		set freqOutput [expr {$freqOutput%round(pow(2,8))}]
		
		set byte0 $freqOutput
		
		sendCommand "WF$byte2 $byte1 $byte0"
	} elseif {$::deviceType == "mk2"} {
		set byte3 [expr {round(floor($freqOutput/pow(2,24)))}]
		set freqOutput [expr {$freqOutput%round(pow(2,24))}]
		
		set byte2 [expr {round(floor($freqOutput/pow(2,16)))}]
		set freqOutput [expr {$freqOutput%round(pow(2,16))}]
		
		set byte1 [expr {round(floor($freqOutput/pow(2,8)))}]
		set freqOutput [expr {$freqOutput%round(pow(2,8))}]
		
		set byte0 $freqOutput
		
		sendCommand "WF$byte3 $byte2 $byte1 $byte0"	
	}
	
}

# Adjust Waveform Amplitude
#--------------------------------
# This is a service procedure for the amplitude slider control.  It converts
# the slider argument into an amplitude value and sends it to the hardware.
proc ::wave::adjustAmplitude {sliderArg} {
	#IS adds:
	#set amplitude [expr {round(4095.0*($sliderArg/100.0))}]
	
	set amplitude [expr {round(3900.0*($sliderArg/100.0))}]
	
	# Set the waveform amplitude to (YYYY/4095)x100%
	sendCommand "WA$amplitude"

}

# Adjust Waveform Offset
#--------------------------------
# This is a service procedure for the offset slider control.  It converts
# the slider argument into an amplitude value and sends it to the hardware.
proc ::wave::adjustOffset {sliderArg} {
	
	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		set offset [expr {round(4095.0*((3.0-$sliderArg)/6.0)-$wave::zeroOffset)}]
		if {$offset < 0} {set offset 0}
		if {$offset > 4095} {set offset 4095}
		set wave::offsetRaw $offset
	} else {
		set offset [expr {round(4095.0*(($sliderArg+4.0)/8.0))-$wave::zeroOffset}]
		if {$offset < 0} {set offset 0}
		if {$offset > 4095} {set offset 4095}
		set wave::offsetRaw $offset
	}
	
	sendCommand "WO$offset"
}

# Manually Set Frequency
#----------------------------
# This procedure is called when the user wants to manually set the waveform generator
# output frequency.  It presents the user with a dialog box where they can enter
# the desired output frequency.
proc ::wave::setFrequency {} {
	variable minFrequencyLimit
	variable maxFrequencyLimit
	variable frequencyDisplay
	variable waveFrequency
	
	#Dialog box for user to enter the new frequency
	set newFreq [Dialog_Prompt newF "New Frequency:"]
	
	if {$newFreq == ""} {return}
	
	#Make sure that we got a valid frequency setting
	if { [string is double -strict $newFreq] } {
		if { $newFreq >= $minFrequencyLimit && $newFreq <= $maxFrequencyLimit} {
			sendFrequency $newFreq
			set waveFrequency [format "%.1f" $newFreq]
			set frequencyDisplay "$waveFrequency Hz"
		} else {
			tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency out of range"	\
			-type ok			\
			-icon warning
		}
	} else {
		
	
		tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency must be a number\nbetween $minFrequencyLimit and $maxFrequencyLimit"	\
			-type ok			\
			-icon warning
		return
	}
	

}

# Open Waveform
#-------------------
# This procedure is called when the user wants to program a custom waveform
# into the device.
proc ::wave::openWaveform {} {
	
	#Get the name of the file
	set fileName [tk_getOpenFile]
	
	#Make sure the user didn't hit cancel
	if {$fileName == ""} {return}
	
	programWaveform $fileName
}

# Program Waveform
#----------------------
# This procedure takes the waveform data stored in "fileName" and sends it to the
# instrument.
proc ::wave::programWaveform {fileName} {

	#Only one upload at a time (see below); returns 1 when the waveform was sent, 0 otherwise
	if {[info exists ::wave::uploading] && $::wave::uploading} {
		puts "Waveform upload already running, ignoring $fileName"
		return 0
	}

	puts "Programming $fileName"

	#Attempt to open the input file
	if [catch {open $fileName r} channel] {
		tk_messageBox \
			-message "Cannot open $fileName" \
			-default ok \
			-icon error \
			-title "File Error"
		puts stderr "Cannot open $fileName"
		return 0
	} else {

		set wavePath [getWavePath]

		set sampleIndex 0
		set samples [list]
		set badLine ""

		while { [gets $channel line] >= 0} {
			set line [string trim $line]
			#Ignore blank lines (e.g. a trailing empty line at the end of the file)
			if {$line == ""} {continue}
			#Samples must be numbers; values such as 1.28e+02 are rounded to the integer the device expects
			if {![string is double -strict $line]} {
				set badLine $line
				break
			}
			set line [expr {int(round($line))}]
			if {$line < 0} {set line 0}
			if {$line > 255} {set line 255}
			lappend samples $line
			incr sampleIndex
		}
		close $channel

		#puts "Samples $samples"

		if {$badLine != ""} {
			tk_messageBox	\
				-message "File contains a value that is not a number:\n$badLine" \
				-default ok \
				-icon error \
				-title "File Error"
			return 0
		}

		if {($::deviceType=="mini")||($::deviceType=="sig")} {
			set totalSamples 256
		} elseif {$::deviceType=="mk2"} {
			set totalSamples 2048
		} else {
			tk_messageBox -message "No device connected." -default ok -icon error -title "File Error"
			return 0
		}

		set sampleLength [llength $samples]

		if {$sampleLength != $totalSamples} {
			tk_messageBox	\
				-message "File contains incorrect number of samples.\n$sampleLength Samples found. $totalSamples expected." \
				-default ok \
				-icon error \
				-title "File Error"
			return 0
		}

		#Disable all waveform buttons while the samples are being sent.  The loop below calls
		#update, so Noise or Load Custom pressed meanwhile used to start a second upload whose
		#samples got mixed with this one; the busy flag also guards against any other caller.
		set buttons {sine square triangle sawtooth custom noise loadCustom saveCustom precise}
		foreach b $buttons {$wavePath.wave.$b configure -state disabled}
		set ::wave::uploading 1

		#"finally": an error during the upload (e.g. the port closed) must not leave the
		#buttons disabled and the busy flag set
		try {
			set sampleIndex 0
			while {$sampleIndex < $totalSamples} {
				set sampleValue [lindex $samples $sampleIndex]

				sendCommand "WC$sampleIndex $sampleValue"
				incr sampleIndex

				update
			}

			sendCommand "Wc"

			::wave::updateDisplay $samples $totalSamples

			set wave::waveFile $fileName
			#For Save Settings: the waveform is this file (Load Custom, Noise), not the last
			#button pressed (it kept e.g. "sine", so Load Settings switched to a sine wave)
			set wave::currentWaveform "file:[file normalize $fileName]"
		} finally {
			set ::wave::uploading 0
			if {[winfo exists $wavePath.wave.sine]} {
				foreach b $buttons {$wavePath.wave.$b configure -state normal}
			}
		}
	}

	#Make sure the waveform controls are enabled
	[getWavePath].freq.freqSlider configure -state normal

	#Make sure we enable the waveform output and disable noise output
	#sendCommand "W W"

	return 1
}

# Update Waveform Display
#-------------------------------
#This procedure updates the waveform display by drawing the waveform supplied
#by "plotData" on the canvas.  Data in the plotData array should be x y pairs.
proc ::wave::updateDisplay {samples totalSamples} {
	set wave::currentWaveformArray $samples
	set wavePath [getWavePath]
	
	# for {set i 0} {$i < $totalSamples} {incr i} {
	# 	puts [lindex $samples $i] 
	# }
	#Update the waveform display
	set plotData {}
	set xScaleFactor [expr {$totalSamples*1.05/90}]
	set yScaleFactor [expr {275.0/100.0}]
	#Get a few samples from the "previous" cycle
	for {set i [expr {$totalSamples - 6}]} {$i < $totalSamples} {incr i} {
		#X-Coordinate
		lappend plotData [expr {5+($i-$totalSamples-6)/$xScaleFactor}]
		#Y-Coordinate
		set sample [lindex $samples $i]
		lappend plotData [expr {52.0+((128-$sample)/$yScaleFactor)}]
	}
	#Draw one complete cycle of the waveform
	for {set i 0} {$i <$totalSamples} {incr i} {
		#X-Coordinate
		lappend plotData [expr {5+(5/$xScaleFactor)+$i/$xScaleFactor}]
		#Y-Coordinate
		set sample [lindex $samples $i]
		lappend plotData [expr {52.0+((128-$sample)/$yScaleFactor)}]
	}
	#Get a few samples from the "next" cycle
	for {set j 0} {$j < 6} {incr j} {
		#X-Coordinate
		lappend plotData [expr {5+5/$xScaleFactor+$j/$xScaleFactor+$i/$xScaleFactor}]
		#Y-Coordinate
		set sample [lindex $samples $j]
		lappend plotData [expr {52.0+((128-$sample)/$yScaleFactor)}]
	}
	
	
	$wavePath.wave.waveDisplay delete waveDisplayData
	
	$wavePath.wave.waveDisplay create line	\
		$plotData	\
		-tag waveDisplayData	\
		-fill red
	
}

#Set Maximum Frequency
#---------------
#This procedure prompts the user for a new max frequency value.
#The frequency supplied by the user is checked to ensure that
#it is a valid number and a valid frequency setting.
proc ::wave::setMaxFrequency {} {
	
	set newMaxFreq [Dialog_Prompt setMaxFreq "New Maximum Frequency:"]
	
	if {$newMaxFreq == ""} { return }
	
	if { [string is double -strict $newMaxFreq]} {
		if {$newMaxFreq > $wave::minFrequency && $newMaxFreq <= $wave::maxFrequencyLimit} {
			set wave::maxFrequency [format "%.1f" $newMaxFreq]
			set wavePath [getWavePath]
			::wave::adjustFrequency [$wavePath.freq.freqSlider get]
		} else {
			tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Invalid Frequency.\nMax frequency is $wave::maxFrequencyLimit."	\
			-type ok			\
			-icon warning
		}
	} else {
		tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency must be a number\nbetween $wave::minFrequencyLimit and $wave::maxFrequencyLimit."	\
			-type ok			\
			-icon warning
		return
	}
}

#Set Minimum Frequency
#---------------
#This procedure prompts the user for a new min frequency value.
#The frequency supplied by the user is checked to ensure that
#it is a valid number and a valid frequency setting.
proc ::wave::setMinFrequency {} {

	set newMinFreq [Dialog_Prompt setMinFreq "New Minimum Frequency:"]
	
	if {$newMinFreq == ""} {return}
	
	if { [string is double -strict $newMinFreq] } {
		if { $newMinFreq < $wave::maxFrequency && $newMinFreq >= $wave::minFrequencyLimit} {
			set wave::minFrequency [format "%.1f" $newMinFreq]
			set wavePath [getWavePath]
			::wave::adjustFrequency [$wavePath.freq.freqSlider get]
		} else {
			tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Invalid Frequency.\nMin frequency is $wave::minFrequencyLimit."	\
			-type ok			\
			-icon warning
		}
	} else {
		tk_messageBox	\
			-title "Invalid Frequency"	\
			-default ok		\
			-message "Frequency must be a number\nbetween $wave::minFrequencyLimit and $wave::maxFrequencyLimit."	\
			-type ok			\
			-icon warning
		return
	}
}

#Set Waveform Amplitude
#---------------
#This procedure prompts the user for a new amplitude value.
#The amplitude supplied by the user is checked to ensure that
#it is a valid number and a valid amplitude setting.
proc ::wave::setAmplitude {} {

	set newWaveAmp [Dialog_Prompt setWaveAmp "New Amplitude:"]
	
	if {$newWaveAmp == ""} {return}
	
	if { [string is double -strict $newWaveAmp] } {
		if { $newWaveAmp <= 100 && $newWaveAmp >= 0} {
			set wave::amplitude [format "%.0f" $newWaveAmp]
			set wavePath [getWavePath]
			::wave::adjustAmplitude [$wavePath.amp.ampSlider get]
		} else {
			tk_messageBox	\
			-title "Invalid Amplitude"	\
			-default ok		\
			-message "Invalid Amplitude.\nAmplitude must be between 0 and 100"	\
			-type ok			\
			-icon warning
		}
	} else {
		tk_messageBox	\
			-title "Invalid Amplitude"	\
			-default ok		\
			-message "Amplitude must be a number\nbetween 0 and 100"	\
			-type ok			\
			-icon warning
		return
	}
}

#Set Waveform Offset
#---------------
#This procedure prompts the user for a new offset value.
#The offset supplied by the user is checked to ensure that
#it is a valid number and a valid offset setting.
proc ::wave::setOffset {} {

	set newWaveOff [Dialog_Prompt setWaveOff "New Offset:"]
	
	if {$newWaveOff == ""} {return}
	
	if { [string is double -strict $newWaveOff] } {
		if { $newWaveOff <= 3.0 && $newWaveOff >= -3.0} {
			set wave::offset [format "%.3f" $newWaveOff]
			set wavePath [getWavePath]
			::wave::adjustOffset [$wavePath.off.offSlider get]
		} else {
			tk_messageBox	\
			-title "Invalid Offset"	\
			-default ok		\
			-message "Invalid Offset.\nOffset must be between -3.0 and 3.0"	\
			-type ok			\
			-icon warning
		}
	} else {
		tk_messageBox	\
			-title "Invalid Offset"	\
			-default ok		\
			-message "Offset must be a number\nbetween -3.0 and 3.0"	\
			-type ok			\
			-icon warning
		return
	}
}

#Zero Waveform Offset
#--------------------
#This procedure takes the current waveform offset slider value and saves it
#as the zero offset for the generator.
proc wave::zeroOffset {} {

	#Without a device nothing reaches its memory (it used to say "zeroed" anyway)
	if {![usbSerial::requireConnection "the waveform zero offset" .waveCal]} {return}

	set answer [tk_messageBox	\
		-title "Zero Offset"	\
		-default no	\
		-message "Zero waveform offset.  Are you sure?"	\
		-type yesno	\
		-icon info
	]
	
	if {$answer != "yes"} {return}
	
	set wave::zeroOffset [expr {2048-$wave::offsetRaw}]

	cal::saveParameter 1 $::nvmAddressWaveOffset
	cal::saveParameter $wave::zeroOffset [expr {$::nvmAddressWaveOffset+16}]

	#The output now is the zero: show it as 0 V.  (The slider kept the old value, e.g. +0.040 V,
	#which Save Settings stored and a reconnect or Load Settings then really sent.)  Setting the
	#slider variable doesn't run the slider command; adjustOffset 0 sends the same output level.
	set wave::offset 0.000
	wave::adjustOffset 0.0

	tk_messageBox	\
		-title "Zero Offset"	\
		-message "Waveform offset zeroed."	\
		-type ok	\
		-icon info	
	
}

#Restore waveform offset calibration
#-----------------------------------
#This procedure checks to see if there is a custom offset stored in the device and restores it
proc wave::restoreZeroOffset {} {
	
	set shiftCalibrated [cal::readParameter $::nvmAddressWaveOffset]
	
	if {$shiftCalibrated=="1"} {
		puts "Custom waveform zero shift calibration detected, loading from device"
	} else {
		puts "No custom waveform zero shift calibration stored in device, using defaults"
		return
	}
	
	set temp [cal::readParameter [expr {$::nvmAddressWaveOffset+16}]]
	
	if {[string is integer -strict $temp]} {
		set wave::zeroOffset $temp
	} else {
		puts "Invalid waveform zero offset detected! $temp"
	}
	

	#Re-send the offset the slider shows, now with the calibrated zero (it sent 0 V, so after a
	#reconnect the output was centred on 0 V while the slider still showed e.g. +1 V)
	wave::adjustOffset [[wave::getWavePath].off.offSlider get]
}

# wave::resendGenerator
#
# Sends the waveform and frequency shown in the generator window to the device again (after a
# network analyzer sweep, which leaves the generator at its last sweep frequency as a sine wave).
# The amplitude slider already follows the sweep; it is sent along so the device matches it.
proc wave::resendGenerator {} {
	set w [getWavePath]
	switch -glob -- $wave::currentWaveform {
		"square" {$w.wave.square invoke}
		"triangle" {$w.wave.triangle invoke}
		"sawtooth" {$w.wave.sawtooth invoke}
		"stored" {$w.wave.custom invoke}
		"file:*" {
			set f [string range $wave::currentWaveform 5 end]
			if {![file readable $f] || ![wave::programWaveform $f]} {$w.wave.sine invoke}
		}
		default {$w.wave.sine invoke}
	}
	wave::sendFrequency $wave::waveFrequency
	wave::adjustAmplitude [$w.amp.ampSlider get]
}

# Precise sine for distortion (THD) measurements (CGM-101)
#----------------------------------------------------------
# The generator plays its 256-entry, 8-bit table through a 24-bit phase accumulator: the GUI's
# 0.2119 Hz per count is a 32 MHz/9 clock over 2^24, and the top 8 bits pick the entry.  When the
# frequency word is a power of two, every entry lasts the same number of clock ticks and the output
# repeats exactly every period, so the table's rounding errors land on exact harmonics (and on
# images around harmonic 256), with nothing between them.  At other words (e.g. exactly 1 kHz) the
# entries last 1 tick more or less from one period to the next, which adds spurs between the
# harmonics.  The tables in "Example Waveforms/Mini/Precise Sine" are half-wave symmetric (the
# table adds no even harmonics) and keep the odd harmonics up to the analyser's bandwidth as small
# as 8 bits allow, by moving the rounding errors to the harmonics above (tools/sine-table.tcl;
# figures for an ideal converter, the real one adds its own).  Loaded into working memory with WC
# like Load Custom; nothing is saved in the device.

#The program folder (where this file is), so the tables don't depend on the working directory
set wave::programDir [file dirname [file normalize [info script]]]
set wave::preciseDir [file join $wave::programDir "Example Waveforms" Mini "Precise Sine"]
#Tables kept clean up to harmonic 5, 11, 23, 47 and 95; above that all harmonics are in the band
#and plain rounding is best
set wave::preciseTables {5 11 23 47 95}
#The dialog's choices (frequency word 2^preciseK, analyser bandwidth in Hz) and its result text.
#Created here: inside the wave procs a new "wave::x" would be looked up as ::wave::wave::x.
set wave::preciseK 12
set wave::preciseBand 20000
set wave::preciseText ""

# The frequency of the power-of-two word 2^k (Hz) in the GUI's own model (wave::sendFrequency:
# word = round(f * calibration / ddsResolution)), so the frequency shown to 0.1 Hz rounds back to
# exactly 2^k for every k the dialog offers (7-16) and any calibration: the display rounding is at
# most 0.24 counts.  (The 32 MHz/9 clock would give 868.1 Hz for 2^12 where this shows 867.9.)
proc wave::evenStepFrequency {k} {
	expr {(1 << $k)*$wave::ddsResolution/$wave::frequencyCalibration}
}

# The table for the frequency 2^k and an analyser bandwidth in Hz: {file highestCleanHarmonic
# harmonicsInBand}
proc wave::preciseTable {k band} {
	set inBand [expr {int($band/[wave::evenStepFrequency $k])}]
	foreach t $wave::preciseTables {
		if {$inBand <= $t} {
			return [list [file join $wave::preciseDir [format "sine-h%02d.dat" $t]] $t $inBand]
		}
	}
	return [list [file join $wave::preciseDir "sine-rounded.dat"] 127 $inBand]
}

# Harmonic distortion of a 256-entry table over output harmonics 2..K (dB, ideal converter), or "".
# The converter holds each entry for 1/256 of a period, so output harmonic m is the table's
# harmonic (m mod 256) times sinc(m/256): above 128 come the images of the table's spectrum, first
# of all the fundamental's own at 255 and 257 (about -48 dBc), which count once the band reaches them.
proc wave::tableTHD {file K} {
	if {[catch {open $file r} ch]} {return ""}
	set tab [string trim [read $ch]]; close $ch
	if {[llength $tab] != 256} {return ""}
	set pi [expr {acos(-1)}]
	#|T(j)|^2 for j = 0..128; a real table has |T(256-j)| = |T(j)|
	for {set k 0} {$k <= 128} {incr k} {
		set re 0.0; set im 0.0
		set n 0
		foreach v $tab {
			set re [expr {$re + $v*cos(2*$pi*$k*$n/256.0)}]
			set im [expr {$im - $v*sin(2*$pi*$k*$n/256.0)}]
			incr n
		}
		set P($k) [expr {$re*$re + $im*$im}]
	}
	set sum 0.0
	for {set m 1} {$m <= $K} {incr m} {
		set j [expr {$m % 256}]
		if {$j > 128} {set j [expr {256 - $j}]}
		set x [expr {$pi*$m/256.0}]
		set p [expr {$P($j)*pow(sin($x)/$x, 2)}]
		if {$m == 1} {set fund $p} else {set sum [expr {$sum + $p}]}
	}
	if {$sum <= 0} {return "below -200"}
	format %.0f [expr {10*log10($sum/$fund)}]
}

proc wave::preciseSine {} {
	if {[winfo exists .preciseSine]} {
		raise .preciseSine
		return
	}
	if {($::deviceType ne "mini") && ($::deviceType ne "sig")} {
		tk_messageBox -title "Precise Sine" -icon info -type ok	\
			-message "The precise sine is made for the CGM-101 (256-entry generator table)."
		return
	}
	set w .preciseSine
	toplevel $w
	wm title $w "Precise Sine"
	wm resizable $w 0 0

	message $w.intro -aspect 400 -text "A sine for distortion (THD) measurements.  At these\
		frequencies every generator table step lasts equally long, so the 8-bit steps only add\
		exact harmonics, and the table keeps the harmonics inside the analyser's bandwidth as\
		small as possible.  Other frequencies add spurs between the harmonics.  Amplitude and\
		offset stay on their sliders."

	labelframe $w.freq -text "Frequency"
	foreach k {16 15 14 13 12 11 10 9 8 7} {
		radiobutton $w.freq.k$k	\
			-text "[format %.1f [wave::evenStepFrequency $k]] Hz"	\
			-variable wave::preciseK	\
			-value $k	\
			-command wave::preciseInfo
		pack $w.freq.k$k -anchor w -padx 5
	}

	labelframe $w.band -text "Analyser bandwidth"
	entry $w.band.value -textvariable wave::preciseBand -width 8 -justify right
	label $w.band.unit -text "Hz"
	label $w.band.hint -text "20000: sound card at 44.1/48 kHz\n40000: at 96 kHz\n80000: at 192 kHz" -justify left
	grid $w.band.value -row 0 -column 0 -padx 5 -pady 3 -sticky w
	grid $w.band.unit -row 0 -column 1 -sticky w
	grid $w.band.hint -row 1 -column 0 -columnspan 2 -padx 5 -sticky w
	bind $w.band.value <KeyRelease> wave::preciseInfo

	label $w.result -textvariable wave::preciseText -justify left -width 44 -anchor w

	frame $w.buttons
	button $w.buttons.load -text "Load" -width 10 -command wave::loadPreciseSine
	button $w.buttons.close -text "Close" -width 10 -command [list destroy $w]
	pack $w.buttons.load $w.buttons.close -side left -padx 5

	grid $w.intro -row 0 -column 0 -columnspan 2 -padx 10 -pady 5 -sticky w
	grid $w.freq -row 1 -column 0 -rowspan 2 -padx 10 -pady 5 -sticky nsw
	grid $w.band -row 1 -column 1 -padx 10 -pady 5 -sticky new
	grid $w.result -row 2 -column 1 -padx 10 -pady 5 -sticky nw
	grid $w.buttons -row 3 -column 0 -columnspan 2 -pady 8

	#Back in the dialog (e.g. after a frequency calibration change): labels and figures again
	bind $w <Activate> {if {"%W" eq ".preciseSine"} wave::preciseInfo}
	wave::preciseInfo
}

# What the chosen frequency and bandwidth give: the table and its distortion in the band
proc wave::preciseInfo {} {
	#The frequency labels follow the frequency calibration (it can change while the dialog is open)
	foreach k {16 15 14 13 12 11 10 9 8 7} {
		if {[winfo exists .preciseSine.freq.k$k]} {
			.preciseSine.freq.k$k configure -text "[format %.1f [wave::evenStepFrequency $k]] Hz"
		}
	}
	set band $wave::preciseBand
	if {![wave::validBand $band]} {
		set wave::preciseText "Bandwidth: a number of Hz,\nup to 1000000"
		return
	}
	lassign [wave::preciseTable $wave::preciseK $band] file clean inBand
	if {$inBand < 3} {
		#The tables add no even harmonics, so with at most harmonic 2 in the band they add nothing
		set wave::preciseText "No odd harmonics in the band.\nTable: [file tail $file]"
		return
	}
	set thd [wave::tableTHD $file $inBand]
	if {$thd eq ""} {
		set wave::preciseText "Table [file tail $file] is missing or not 256 values"
		return
	}
	set images ""
	if {$inBand >= 255} {
		#From harmonic 255 on the table's step images are in the band and dominate the figure
		set images "\nincl. the step images at 255f and 257f\n(about -48 dBc; no table removes them)"
	}
	set wave::preciseText "Harmonics 2 to $inBand are in the band.\nTable: [file tail $file]\nTable THD in the band: $thd dB$images\n(ideal converter; the generator's own\nconverter adds to this)"
}

# A usable analyser bandwidth: a finite number of Hz, at most 1 MHz ("Inf" passes string is double)
proc wave::validBand {band} {
	expr {[string is double -strict $band] && ($band > 0) && ($band <= 1e6)}
}

proc wave::loadPreciseSine {} {
	if {$usbSerial::serialStatus ne "Connected"} {
		tk_messageBox -parent .preciseSine -icon warning -title "Not Connected" -type ok	\
			-message "No device is connected.\nConnect with Hardware > Connect... and try again."
		return
	}
	#The network analyzer drives the generator itself (and hides the generator window): a table and
	#frequency sent during a sweep would put a point at the wrong frequency
	if {$::opMode ne "CircuitGear"} {
		tk_messageBox -parent .preciseSine -icon warning -title "Precise Sine" -type ok	\
			-message "The network analyzer is using the generator.\nGo back to the oscilloscope and try again."
		return
	}
	#The choice as it is now: the upload takes a while and keeps the window responsive, so a radio
	#button clicked meanwhile must not give another frequency than the table was chosen for
	set band $wave::preciseBand
	set k $wave::preciseK
	if {![wave::validBand $band]} {return}
	set file [lindex [wave::preciseTable $k $band] 0]
	set load .preciseSine.buttons.load
	if {[winfo exists $load]} {$load configure -state disabled}
	set ok [wave::programWaveform $file]
	if {[winfo exists $load]} {$load configure -state normal}
	if {!$ok} {return}
	#The frequency as the display shows it; wave::sendFrequency turns it back into the word 2^k
	set f [format %.1f [wave::evenStepFrequency $k]]
	set wave::waveFrequency $f
	wave::sendFrequency $f
	set wave::frequencyDisplay "$f Hz"
}

proc wave::waveCal {} {

	#Create a new window for the calibration controls
	if {[winfo exists .waveCal]} {
		raise .waveCal
		return
	}
	toplevel .waveCal
	wm title .waveCal "Waveform Calibration"

	labelframe .waveCal.freq	\
		-text "Waveform Frequency"
	
	scale .waveCal.freq.calSlider	\
		-from 0.90	\
		-to 1.10	\
		-resolution	0.001	\
		-tickinterval 0.05	\
		-showvalue true	\
		-orient horizontal	\
		-length 300	\
		-variable wave::frequencyCalibration	\
		-command wave::setFreqCalibration
	
	button .waveCal.freq.calSave	\
		-text "Save Calibration"	\
		-command wave::saveFreqCalibration
	
	button .waveCal.exit	\
		-text "Exit"	\
		-command {destroy .waveCal}
	
	grid .waveCal.freq.calSlider -row 0 -column 0
	grid .waveCal.freq.calSave -row 1 -column 0
	
	labelframe .waveCal.offset	\
		-text "Waveform Offset"
	
	button .waveCal.offset.save	\
		-text "Zero Offset"	\
		-command wave::zeroOffset
	
	grid .waveCal.offset.save -row 0 -column 0 -sticky we -padx 25 -pady 5
	
	grid .waveCal.freq -row 0 -column 0 -padx 10 -pady 10 -sticky we
	grid .waveCal.offset -row 1 -column 0 -padx 10 -pady 10 -sticky we
	grid .waveCal.exit -row 2 -column 0 -sticky we
}

# The frequency calibration slider: the frequency shown stays and the word follows it, except for an
# even-step word (a power of two, 2^7 to 2^16, as Precise Sine sets): that word stays, so every
# generator table entry still lasts equally long, and the frequency shown follows the calibration
# instead (wave::evenStepFrequency).  Sending the shown frequency with the new calibration made the
# word 4096 into e.g. 4093, which adds spurs between the harmonics (a -52 dB spur at 3957).
proc wave::setFreqCalibration {sliderValue} {
	variable frequencyCalibration

	set word [expr {[info exists ::wave::lastWord] ? $::wave::lastWord : 0}]
	for {set k 7} {$k <= 16} {incr k} {
		if {$word == (1 << $k)} {
			set f [format %.1f [wave::evenStepFrequency $k]]
			set ::wave::waveFrequency $f
			set ::wave::frequencyDisplay "$f Hz"
			break
		}
	}
	wave::sendFrequency  $wave::waveFrequency
}

proc wave::saveFreqCalibration {} {

	if {![usbSerial::requireConnection "the frequency calibration" .waveCal]} {return}

	cal::saveParameter $wave::frequencyCalibration $::nvmAddressFrequency
}

proc wave::readFreqCalibration {} {
	
	set temp [cal::readParameter $::nvmAddressFrequency]
	
	if {[string is double -strict $temp]} {
		if {($temp >= 0.90) && ($temp <= 1.10)} {
			set wave::frequencyCalibration $temp
			puts "Frequency calibration restored. $temp"
		} else {
			puts "Wave frequency calibration out of range! $temp"
		}
	} else {
		puts "Invalid frequency calibration: $temp"
	}
}

proc wave::selectWaveTriggerMode {} {
	if {$wave::waveTriggerMode == "triggered"} {
		sendCommand "WM1"
		if {$wave::waveOutputMode=="toneBurst"} {
			wave::checkTriggeredToneBurst
		}
		wave::updateRepeatCycles
	} else {
		sendCommand "WM0"
	}
}

proc wave::selectWaveOutputMode {} {
	switch $wave::waveOutputMode {
		"continuous" {
			sendCommand "WV0"
		} "toneBurst" {
			sendCommand "WV1"
			if {$wave::waveTriggerMode=="triggered"} {
				wave::checkTriggeredToneBurst
				wave::updateRepeatCycles
			}
		}
	}
}

proc wave::checkTriggeredToneBurst {} {

	set temp [expr {($wave::onCycles+$wave::offCycles)*$wave::repeatCycles}]

	if {[expr {65535.0/$temp}] < 1} {
		tk_messageBox	\
			-message "The total number of cycles: (on + off) x repeat\nmust be less than 65535."	\
			-default ok	\
			-icon error	\
			-title "Value Error"
		set trigger::repeatCycles 1
	}
}

proc wave::selectTriggerSource {} {
	switch $wave::triggerSource {
		"external" {
			sendCommand "WS0"
		} "manual" {
			sendCommand "WS1"
		}
	}
}

proc wave::modifyOnCycles {} {

	set newCycles [Dialog_Prompt setOn "New Value:"]
	
	if {$newCycles== ""} {return}
	
	if {[string is integer -strict $newCycles]!=1} {
		tk_messageBox	\
			-message "Value must be an integer."	\
			-default ok	\
			-icon error	\
			-title "Value Error"
		puts stderr "Value must be an integer."
		return
	}
	
	if {($newCycles < 0) || ($newCycles>65535)} {
		tk_messageBox	\
			-message "Threshold must be between 0 and 65535."	\
			-default ok	\
			-icon error	\
			-title "Value Error"
		puts stderr "Value Error"
		return
	}
	
	set wave::onCycles $newCycles
	
	wave::updateOnCycles
	wave::updateRepeatCycles

}

proc wave::updateOnCycles {} {
	variable onCycles
	
	set temp [expr {65536-$onCycles}]
		
	set byte1 [expr {round(floor($temp/pow(2,8)))}]
	set byte0 [expr {$temp%round(pow(2,8))}]
	
	sendCommand "WZ$byte1 $byte0"
	
}

proc wave::modifyOffCycles {} {
	
	set newCycles [Dialog_Prompt setOn "New Value:"]
	
	if {$newCycles== ""} {return}
	
	if {[string is integer -strict $newCycles]!=1} {
		tk_messageBox	\
			-message "Value must be an integer."	\
			-default ok	\
			-icon error	\
			-title "Value Error"
		puts stderr "Value must be an integer."
		return
	}
	
	if {($newCycles < 0) || ($newCycles>65535)} {
		tk_messageBox	\
			-message "Threshold must be between 0 and 65535."	\
			-default ok	\
			-icon error	\
			-title "Value Error"
		puts stderr "Value Error"
		return
	}
	
	set wave::offCycles $newCycles
	
	wave::updateOffCycles
	wave::updateRepeatCycles
	
}

proc wave::updateOffCycles {} {
	variable offCycles
	
	set temp [expr {65536-$offCycles}]
	
	set byte1 [expr {round(floor($temp/pow(2,8)))}]
	set byte0 [expr {$temp%round(pow(2,8))}]
	
	sendCommand "Wz$byte1 $byte0"

}

proc wave::modifyRepeatCycles {} {
	
	set newCycles [Dialog_Prompt setOn "New Value:"]
	
	if {$newCycles== ""} {return}
	
	if {[string is integer -strict $newCycles]!=1} {
		tk_messageBox	\
			-message "Value must be an integer."	\
			-default ok	\
			-icon error	\
			-title "Value Error"
		puts stderr "Value must be an integer."
		return
	}
	

	if {($newCycles < 0) || ($newCycles>65535)} {
		tk_messageBox	\
			-message "Value must be between 0 and 65535."	\
			-default ok	\
			-icon error	\
			-title "Value Error"
		puts stderr "Value Error"
		return
	}
	
	set wave::repeatCycles $newCycles

	wave::updateRepeatCycles
}

proc wave::updateRepeatCycles {} {
	variable repeatCycles

	if {($wave::waveTriggerMode=="triggered")&&($wave::waveOutputMode=="toneBurst")} {
		wave::checkTriggeredToneBurst
		set temp [expr {65536-($wave::onCycles+$wave::offCycles)*$repeatCycles}]
		if {$temp < 0} {set temp 0}
	} else {
		set temp [expr {65536-$repeatCycles}]
	}
	
	set byte1 [expr {round(floor($temp/pow(2,8)))}]
	set byte0 [expr {$temp%round(pow(2,8))}]
	
	sendCommand "WY$byte1 $byte0"
}
