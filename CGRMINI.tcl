#File: CGRMINI.tcl
#Syscomp Unified CircuitGear GUI
#CGR-MINI Device-specific procedures and values

#JG
#Copyright 2015 Syscomp Electronic Design
#www.syscompdesign.com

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

namespace eval scope {
	set sampleDepth 1024
}

namespace eval vertical {
	variable stepSizeHighDefault 0.025
	variable stepSizeLowDefault 0.002481
	
	variable stepSizeAHigh $stepSizeHighDefault
	variable stepSizeALow $stepSizeLowDefault
	variable stepSizeBHigh $stepSizeHighDefault
	variable stepSizeBLow $stepSizeLowDefault
}

#This file is sourced again on every (re)connect.  The user's settings below (trigger hysteresis,
#timebase) are only initialised the first time: resetting them on a reconnect left the GUI in scan
#or strip chart mode while the timebase said 2 ms/div.
set firstMiniLoad [expr {![info exists ::cgrMiniLoaded]}]
set ::cgrMiniLoaded 1

#Hysteresis in half A/D steps either side of the trigger level.  Measured on a CGM-101 (1 kHz sine,
#250 kS/s): with 15 15 or less the hardware fired on the wrong slope in about 70% of the captures,
#with 20 20 to 60 60 never; 25 leaves some margin.  The hysteresis cursors can't be dragged below
#minHysteresis (cursor::moveHysteresis, trigger::updateHysteresis).
namespace eval trigger {
	if {$::firstMiniLoad} {
		set triggerHigh 25
		set triggerLow 25
	}
	set minHysteresis 20
}

namespace eval timebase {
	set baseSamplingRate 2.0E6
	if {$::firstMiniLoad} {set timebaseSetting 0.001}
	set validTimebases {	\
		{1E-6 1}	\
		{2E-6 1}	\
		{5E-6 1}	\
		{10E-6 1}	\
		{20E-6 1}	\
		{50E-6 1}	\
		{100E-6 2} \
		{200E-6 3} \
		{500E-6 5} \
		{1E-3 6}	\
		{2E-3 7}	\
		{5E-3 8}	\
		{10E-3 9}	\
		{20E-3 A}	\
		{50E-3 B}	\
		{100E-3 C}	\
		{200E-3 D}	\
		{500E-3 E}	\
		{1 F}	\
		{2 G}	\
		{5 H}	\
		{10 I}	\
		{20 J}
		}
	if {$::firstMiniLoad} {
		set timebaseIndex 10
		set newTimebaseIndex $timebaseIndex
	}
	#Rates shown in the offset calibration window (from timebase::offsetCalRates in timebase.tcl)
	set samplingRates [lmap rate $offsetCalRates {lindex $rate 0}]
}

proc timebase::getSamplingRate {} {
	variable timebaseIndex
	variable validTimebases

	switch [timebase::getPrescaler] {
		"0" {return 2.0E6}
		"1" {return 1.0E6}
		"2" {return 500.0E3}
		"3" {return 250.0E3}
		"4" {return 125.0E3}
		"5" {return 62.5E3}
		"6" {return 51200.0}
		"7" {return 25600.0}
		"8" {return 10240.0}
		"9" {return 5120.0}
		"A" {return 2560.0}
		"B" {return 1024.0}
		"C" {return 512.0}
		"D" {return 50.0}
		"E" {return 20.0}
		"F" {return 10.0}
		"G" {return 5.0}
		"H" {return 2.0}
		"I" {return 1.0}
		"J" {return 0.5}
		default {return "?"}
	}

}


#Process Response
#-------------------
#This procedure processes the message received from the instrument.  It examines
#the "responseType" and calls the appropriate routine to deal with the message.
proc ::usbSerial::processResponse {} {
		
	#Read in all available data from the serial port
	set incomingData [read $::portHandle]
	
	#Convert the data bytes into signed integers
	if { [llength {$incomingData}] > 0 } {
		binary scan $incomingData c* signed
		#Convert the bytes into unsigned integers (0-255)
		foreach byte $signed {
			lappend ::usbSerial::receivedData [lindex $::usbSerial::cvt [expr {$byte & 255}]]
		}
	}
	
	#See if we have data in the buffer to process
	if {[llength $usbSerial::receivedData] > 0} {
		set usbSerial::responseType [lindex $::usbSerial::receivedData 0]
		set usbSerial::responseType [format %c $usbSerial::responseType]
	} else {
		return
	}
		
	#Get the total length of the message (number of bytes)
	set responseLength [llength $usbSerial::receivedData]
	
	#Process the message based on it's message type
	switch $usbSerial::responseType {
		"D" {
			#Data from scope capture
			if {$responseLength >=4098} {
				#Sort out data received from scope
				set temp [lrange $usbSerial::receivedData 1 4098]
				#Deal with left-over data in the receive buffer
				if {$responseLength > 4098} {
					set usbSerial::receivedData [lrange $usbSerial::receivedData 4098 end]
				} else {
					set usbSerial::receivedData {}
				}
				#Process the capture data returned from the scope
				scope::processData $temp
			} else {
				#puts "Waiting for more data!"
				return
			}
		} "T" {
			if {$responseLength >=5} {
				set temp [lrange $usbSerial::receivedData 1 2]
				set bufferTemp [lrange $usbSerial::receivedData 3 4]
				if {$responseLength > 5} {
					set usbSerial::receivedData [lrange $usbSerial::receivedData 5 end]
				} else {
					set usbSerial::receivedData {}
				}
				set ::triggerCount [expr {[lindex $temp 0]*256 + [lindex $temp 1]}]
				set ::bufferPtr [expr {[lindex $bufferTemp 0]*256 + [lindex $bufferTemp 1]}]
				#puts "temp $temp"
				puts "Trigger Count $::triggerCount"
				puts "Buffer Ptr $::bufferPtr"
			} else {
				return
			}
		} "e" {
			if {$responseLength >= 2} {
				set usbSerial::eepromData [lindex $usbSerial::receivedData 1]
				if {$responseLength > 2} {
					set usbSerial::receivedData [lrange $usbSerial::receivedData 2 end]
				} else {
					set usbSerial::receivedData {}
				}
			} else {
				return
			}
		} "S" {
			if {$responseLength >=5} {
				set temp [lrange $usbSerial::receivedData 1 4]
				if {$responseLength > 5} {
					set usbSerial::receivedData [lrange $usbSerial::receivedData 5 end]
				} else {
					set usbSerial::receivedData {}
				}
				scope::stripChartSample $temp
			} else {
				return
			}
		} "s" {
			#Strip chart buffer is empty
			if {$responseLength >= 1} {
				if {$responseLength > 1} {
					set usbSerial::receivedData [lrange $usbSerial::receivedData 1 end]
				} else {
					set usbSerial::receivedData {}
				}
				#Schedule the next sample request.  This only arms a timer (scope::stripChartSample
				#uses "after"), so it can't loop here; skipping it when more bytes followed the "s"
				#stopped the polling until the watchdog restarted it 2 s later.
				scope::stripChartSample {}
				#if {($timebase::timebaseMode == "scan")} {
				#	sendCommand F
				#} elseif {($timebase::timebaseMode == "strip")&&($scope::stripChartEnabled)} {
				#	sendCommand F
				#}
			} else {
				return
			}
		} "I" {
			if {$responseLength >=2} {
				set temp [lrange $usbSerial::receivedData 0 1]
				if {$responseLength > 2} {
					set usbSerial::receivedData [lrange $usbSerial::receivedData 2 end]
				} else {
					set usbSerial::receivedData {}
				}
				digio::updateDigIn [lindex $temp 1]
			} else {
				return
			}
		} "W" {
			#puts "Received [lrange $usbSerial::receivedData 1 25]"
			if {$responseLength >=257} {
				set waveformData [lrange $usbSerial::receivedData 1 256]
				if {$responseLength > 257} {
					set usbSerial::receivedData [lrange $usbSerial::receivedData 257 end]
				} else {
					set usbSerial::receivedData {}
				}
				wave::updateDisplay $waveformData 256
			} else {
				return
			}
		} default {
			#We received an unknown message type
			puts "Unknown response: $usbSerial::responseType"
			set temp [llength $usbSerial::receivedData]
			#Only the start of the bytes: printing a whole capture (10000+ characters on one line)
			#froze the program for 10 s or more when the console window is in use
			puts "Buffer length $temp, discarded: [lrange $usbSerial::receivedData 0 31][expr {$temp > 32 ? { ...} : {}}]"
			set usbSerial::receivedData {}
			#The thrown-away bytes were probably the reply we were waiting for: ask again
			scope::recoverLostCapture
		}
	}	
	
	incr ::statusState
	if {$::statusState > 14} {
		set ::statusState 0
	}
	.connection configure -image $::statusImage($::statusState)
	
	#If there is more data in the receive buffer, repeat this procedure
	if { [llength $usbSerial::receivedData] > 0 } {
		usbSerial::processResponse
	}

}

# scope::saveOffsets
#
# Save the current offset calibration values in the software to the hardware.
proc scope::saveOffsets {} {
	if {![usbSerial::requireConnection "the offsets" .offset]} {return}
	variable offsetALow
	variable offsetAHigh
	variable offsetBLow
	variable offsetBHigh
	
	#Replace the button with a progress bar while we save the values
	set scope::saveOffsetProgress 0
	
	set pos [grid info .offset.saveCal]
	grid remove .offset.saveCal
	grid .offset.saveProgress -row 3 -column 0 -pady 5 -columnspan 2
	update
	
	set sampleIndex 0
	set address $::nvmAddressOffsets
	for {set i 0} {$i <7} {incr i} {
	
		puts "Sample Index $sampleIndex"
		
		#Convert channel A calibration offsets to 12-bit unsigned values
		set aLow [expr {2047-[lindex $scope::aLowOffsets $sampleIndex]}]
		set aHigh [expr {2047-[lindex $scope::aHighOffsets $sampleIndex]}]
		
		#Convert channel B calibration offsets to 12-bit unsigned values
		set bLow [expr {2047-[lindex $scope::bLowOffsets $sampleIndex]}]
		set bHigh [expr {2047-[lindex $scope::bHighOffsets $sampleIndex]}]
		
		#Write the low range offsets for channel A to the device
		set byte1 [expr {round(floor($aLow/pow(2,8)))}]
		set byte0 [expr {$aLow%round(pow(2,8))}]
		sendCommand "E $address $byte1"
		after 100
		incr scope::saveOffsetProgress
		update
		incr address
		sendCommand "E $address $byte0"
		after 100
		incr scope::saveOffsetProgress
		update
		
		#Write the high range offsets for channel A to the device
		set byte1 [expr {round(floor($aHigh/pow(2,8)))}]
		set byte0 [expr {$aHigh%round(pow(2,8))}]
		incr address
		sendCommand "E $address $byte1"
		after 100
		incr scope::saveOffsetProgress
		update
		incr address
		sendCommand "E $address $byte0"
		after 100
		incr scope::saveOffsetProgress
		update
		
		#Write the low range offsets for channel B to the device
		set byte1 [expr {round(floor($bLow/pow(2,8)))}]
		set byte0 [expr {$bLow%round(pow(2,8))}]
		incr address
		sendCommand "E $address $byte1"
		after 100
		incr scope::saveOffsetProgress
		update
		incr address
		sendCommand "E $address $byte0"
		after 100
		incr scope::saveOffsetProgress
		update
		
		#Write the high range offsets for channel B to the device
		set byte1 [expr {round(floor($bHigh/pow(2,8)))}]
		set byte0 [expr {$bHigh%round(pow(2,8))}]
		incr address
		sendCommand "E $address $byte1"
		update
		after 100
		incr scope::saveOffsetProgress
		incr address
		sendCommand "E $address $byte0"
		update
		after 100
		incr scope::saveOffsetProgress
		
		incr address
		
		incr sampleIndex
	
	}
	
	#The save goes on when the window is closed meanwhile; then report over the main window
	#(it used to fail with an error because .offset was gone)
	if {[winfo exists .offset]} {
		grid remove .offset.saveProgress
		grid .offset.saveCal -row 3 -column 0 -pady 5 -columnspan 2
		set parent .offset
	} else {
		set parent .
	}

	tk_messageBox	\
		-default ok	\
		-message "Offsets saved to device."	\
		-parent $parent	\
		-title "Offsets Saved"	\
		-type ok
	
}

# scope::restoreOffsetCal
#
# Read offset calibration values from the device.
proc scope::restoreOffsetCal {} {

	set address $::nvmAddressOffsets
	
	for {set sampleIndex 0} {$sampleIndex < 7} {incr sampleIndex} {
		#8 bytes per sampling rate: A low, A high, B low, B high offsets, high byte first.
		#All 8 are read before any is used, so a missed reply never leaves a half-updated slot.
		set bytes {}
		for {set i 0} {$i < 8} {incr i} {
			set byte [cal::readEepromByte $address]
			if {$byte eq ""} {
				puts "Scope offsets: no answer from the device, keeping the defaults"
				return
			}
			#Check to see if the value is "blank" (unprogrammed eeprom)
			if {($i == 0) && ($byte == 255)} {
				puts "No scope offsets stored in hardware"
				return
			}
			lappend bytes $byte
			incr address
		}
		lassign $bytes aLow1 aLow0 aHigh1 aHigh0 bLow1 bLow0 bHigh1 bHigh0
		lset scope::aLowOffsets  $sampleIndex [expr {2047-(256*$aLow1+$aLow0)}]
		lset scope::aHighOffsets $sampleIndex [expr {2047-(256*$aHigh1+$aHigh0)}]
		lset scope::bLowOffsets  $sampleIndex [expr {2047-(256*$bLow1+$bLow0)}]
		lset scope::bHighOffsets $sampleIndex [expr {2047-(256*$bHigh1+$bHigh0)}]
		puts "Data $bytes"
	}
	
	puts "Scope offsets restored.$address"

}

# scope::showOffsetCal
#
# Display a window with sliders which lets the user adjust the offset
# calibration values for the device.
proc scope::showOffsetCal {} {

	#The calibration sets the sampling rates of normal mode.  In strip chart or scan mode it
	#stopped and erased the strip chart recording without asking; now it first switches to
	#normal sampling, asking before a recording that isn't on disk is cleared.
	if {![timebase::leaveStripScan "Opening the offset calibration"]} {return}

	#Check to see if the window is already open
	if {![winfo exists .offset]} {

		#Create a new window
		toplevel .offset
		wm title .offset "Scope Offset Calibration"
		wm iconname .offset "Offset"
		wm resizable .offset 0 0
		#The sliders send plain offsets; restore the ground-marker shift when the window closes
		bind .offset <Destroy> {if {"%W" eq ".offset"} {catch scope::restoreShift}}
		
		#Combobox for selecting sampling rate
		label .offset.sampleLabel	\
			-text "Sampling Rate:"	
		ttk::combobox .offset.sampleRate	\
			-values $timebase::samplingRates	\
			-textvariable scope::offsetSampleRate	\
			-state readonly
		set scope::offsetSampleRate [lindex $timebase::samplingRates 0]
		bind .offset.sampleRate <<ComboboxSelected>> scope::selectOffsetSamplingRate

		
		#Frame to hold offset controls
		labelframe .offset.controlsA	\
			-text "Channel A"	\
			-relief groove	\
			-borderwidth 2
			
		#Combobox for selecting the range
		ttk::combobox .offset.controlsA.rangeSelector	\
			-values {"High Range (500mV - 5V)" "Low Range (20mV - 200mV)"}	\
			-textvariable scope::offsetARange	\
			-state readonly
		set scope::offsetARange "High Range (500mV - 5V)"
		bind .offset.controlsA.rangeSelector <<ComboboxSelected>> "scope::selectOffsetRange A"
		
		#Channel A High Range Offset Controls
		scale .offset.controlsA.aOffset	\
			-from -300	\
			-to 300	\
			-length 150	\
			-resolution 1	\
			-showvalue 1	\
			-variable scope::offsetA	\
			-command "scope::offsetAdjustment A"
			
		grid .offset.controlsA.rangeSelector -row 0 -column 0
		grid .offset.controlsA.aOffset -row 1 -column 0
		
		#Frame to hold offset controls
		labelframe .offset.controlsB	\
			-text "Channel B"	\
			-relief groove	\
			-borderwidth 2
			
		#Combobox for selecting the range
		ttk::combobox .offset.controlsB.rangeSelector	\
			-values {"High Range (500mV - 5V)" "Low Range (20mV - 200mV)"}	\
			-textvariable scope::offsetBRange	\
			-state readonly
		set scope::offsetBRange "High Range (500mV - 5V)"
		bind .offset.controlsB.rangeSelector <<ComboboxSelected>> "scope::selectOffsetRange B"
		
		#Channel A High Range Offset Controls
		scale .offset.controlsB.bOffset	\
			-from -300	\
			-to 300	\
			-length 150	\
			-resolution 1	\
			-showvalue 1	\
			-variable scope::offsetB	\
			-command "scope::offsetAdjustment B"
			
		grid .offset.controlsB.rangeSelector -row 0 -column 0
		grid .offset.controlsB.bOffset -row 1 -column 0
		
		#Button for autocalibration
		button .offset.autoCal	\
			-text "Auto Calibrate..."	\
			-command scope::autoOffsetCalibration
		
		#Button to save values to the hardware
		button .offset.saveCal	\
			-text "Save Calibration Values to Device"	\
			-command scope::saveOffsets
			
		#Progress bar for saving values to the hardware
		set scope::saveOffsetProgress 0
		ttk::progressbar .offset.saveProgress	\
			-orient horizontal	\
			-length 200	\
			-mode determinate	\
			-maximum 48	\
			-variable scope::saveOffsetProgress
		
		grid .offset.sampleLabel -row 0 -column 0
		grid .offset.sampleRate -row 0 -column 1
		grid .offset.controlsA -row 1 -column 0
		grid .offset.controlsB -row 1 -column 1
		grid .offset.autoCal -row 2 -column 0 -columnspan 2
		grid .offset.saveCal -row 3 -column 0 -pady 5 -columnspan 2
		
		#Initalize
		scope::selectOffsetSamplingRate
		scope::selectOffsetRange A
		scope::selectOffsetRange B
		
	} else {
		#Get rid of the old offset cal window and create a new one
		destroy .offset
		scope::showOffsetCal
	}

}

# scope::offsetCalEntry
#
# Timebase index and offset slot for the rate selected in the offset calibration window,
# from timebase::offsetCalRates (the same table the running scope uses)
proc scope::offsetCalEntry {} {
	foreach rate $timebase::offsetCalRates {
		lassign $rate label timebaseIndex slot
		if {$label eq $scope::offsetSampleRate} {
			return [list $timebaseIndex $slot]
		}
	}
	#Unknown text: use the first rate
	lassign [lindex $timebase::offsetCalRates 0] label timebaseIndex slot
	set scope::offsetSampleRate $label
	return [list $timebaseIndex $slot]
}

# scope::selectOffsetSamplingRate
#
# Selects the appropriate timebase setting to match the current
# sampling rate in the offset calibration window
proc scope::selectOffsetSamplingRate {} {

	lassign [scope::offsetCalEntry] timebaseIndex sampleIndex
	set timebase::newTimebaseIndex $timebaseIndex
	
	set scope::offsetALow [lindex $scope::aLowOffsets $sampleIndex]
	set scope::offsetAHigh [lindex $scope::aHighOffsets $sampleIndex]
	set scope::offsetBLow [lindex $scope::bLowOffsets $sampleIndex]
	set scope::offsetBHigh [lindex $scope::bHighOffsets $sampleIndex]
	
	timebase::adjustTimebase update
	
	scope::selectOffsetRange A
	scope::selectOffsetRange B

}

# scope::saveOffsetToArray
#
# Saves the slider offsets to the offset arrays.
proc scope::saveOffsetToArray {} {

	set sampleIndex [lindex [scope::offsetCalEntry] 1]

	set scope::aLowOffsets [lreplace $scope::aLowOffsets $sampleIndex $sampleIndex $scope::offsetALow]
	set scope::aHighOffsets [lreplace $scope::aHighOffsets $sampleIndex $sampleIndex $scope::offsetAHigh]
	set scope::bLowOffsets [lreplace $scope::bLowOffsets $sampleIndex $sampleIndex $scope::offsetBLow]
	set scope::bHighOffsets [lreplace $scope::bHighOffsets $sampleIndex $sampleIndex $scope::offsetBHigh]
	

}

# scope::autoOffsetCabliration
#
# Iterates through all available sampling rates and calibrates the offset for each input channel and gain setting.
proc scope::autoOffsetCalibration {} {

	set answer [tk_messageBox	\
		-default no	\
		-icon warning	\
		-message "WARNING: Auto-Calibrate will replace all scope offset values.\nThis process will take 1-2 minutes\nWould you like to continue?"	\
		-parent .offset	\
		-title "Auto-Calibrate Warning"	\
		-type yesno]
		
	if {$answer=="no"} {return}

	#The calibration needs normal captures: in strip chart / scan mode or another operating
	#mode no capture ever arrives and it would wait forever
	if {($::opMode ne "CircuitGear") || ($timebase::timebaseMode ne "normal")} {
		tk_messageBox	\
			-default ok	\
			-icon warning	\
			-message "Auto-Calibrate needs the oscilloscope in normal mode.\nSwitch to CircuitGear mode with a timebase faster than strip chart / scan mode and try again."	\
			-parent .offset	\
			-title "Auto-Calibrate"	\
			-type ok
		return
	}

	tk_messageBox	\
		-default ok	\
		-icon warning	\
		-message "Remove all input signals, disconnect all BNC inputs and click OK to proceed"	\
		-parent .offset	\
		-title "Remove Input Sources"		\
		-type ok

	#Create a window to display the automatic offset calibration progress bar
	toplevel .autoOffset
	wm title .autoOffset "Automatic Offset Calibration"
	wm iconname .autoOffset "Auto Offset"
	wm resizable .autoOffset 0 0
	#Closing the window cancels the calibration (scope::calculateAverage checks the flag)
	set ::scope::autoOffsetAbort 0
	wm protocol .autoOffset WM_DELETE_WINDOW {
		set ::scope::autoOffsetAbort 1
		set scope::scopeOffsetData cancelled
	}

	#Create a label to display the auto-calibration status
	set scope::autoOffsetStatus "Initializing..."
	label .autoOffset.status	\
		-textvariable scope::autoOffsetStatus
	
	#Create a progress bar
	set scope::autoOffsetProgress 0
	ttk::progressbar .autoOffset.progress	\
		-orient horizontal	\
		-length 200	\
		-mode determinate	\
		-maximum 12	\
		-variable scope::autoOffsetProgress
		
	grid .autoOffset.status -row 0 -column 0
	grid .autoOffset.progress -row 1 -column 0
	
	raise .autoOffset
	focus .autoOffset
	grab .autoOffset
	
	#Use single-shot trigger during auto-calibration
	set trigger::triggerMode "Single-Shot"
	trigger::selectTriggerMode
	trigger::manualTrigger

	#Flag to indicate that we are calibrating the offsets
	set scope::scopeOffsetCalibrationInProgress 1

	#The search stores its test values in the offset tables; keep the old tables to put back
	#if the calibration is cancelled or fails
	set savedOffsets [list $scope::aLowOffsets $scope::aHighOffsets $scope::bLowOffsets $scope::bHighOffsets]

	#Iterate through each sampling rate.  scope::calculateAverage raises an OFFSETCAL error when no
	#capture arrives or the window is closed; stop cleanly then instead of waiting forever.
	set failed [catch {
	foreach sampleRate $timebase::samplingRates {
		#Update the sampling rate
		set scope::offsetSampleRate $sampleRate
		scope::selectOffsetSamplingRate
	
		#Select High Range for both channels
		set scope::autoOffsetStatus "Sample Rate: $sampleRate, Range: 0.5 - 5.0V"
		set vertical::verticalIndexA 5
		set vertical::verticalIndexB 5
		vertical::updateIndicator .scope.verticalA A
		vertical::updateIndicator .scope.verticalB B
		vertical::updateVertical
		
		set scope::offsetARange "High Range (500mV - 5V)"
		set scope::offsetBRange "High Range (500mV - 5V)"
		scope::selectOffsetRange A
		scope::selectOffsetRange B
		
		#Zero the offsets
		scope::zeroOffset A
		scope::zeroOffset B
		
		#Update the progress bar
		incr scope::autoOffsetProgress
		update
		
		#Select Low Range for both channels
		set scope::autoOffsetStatus "Sample Rate: $sampleRate, Range: 10mV - 200mV"
		set scope::offsetARange "Low Range (20mV - 200mV)"
		set scope::offsetBRange "Low Range (20mV - 200mV)"
		scope::selectOffsetRange A
		scope::selectOffsetRange B
		
		#Zero the offsets
		scope::zeroOffset A
		scope::zeroOffset B
		
		#Update the progress bar
		incr scope::autoOffsetProgress
		update

	}
	} msg opts]

	set trigger::triggerMode "Auto"
	trigger::selectTriggerMode

	set scope::scopeOffsetCalibrationInProgress 0
	if {$failed} {
		#Cancelled or failed: put the previous offsets back (the half-searched test values shifted
		#the trace by up to about 1.9 V) and apply the ones for the current sampling rate
		lassign $savedOffsets ::scope::aLowOffsets ::scope::aHighOffsets ::scope::bLowOffsets ::scope::bHighOffsets
		catch {timebase::adjustTimebase update}
	}
	#Calibration sent plain offsets: put the ground-marker shift back
	scope::restoreShift

	if {$failed} {
		catch {grab release .autoOffset}
		destroy .autoOffset
		if {[dict get $opts -errorcode] ne "OFFSETCAL"} {
			#An unexpected error: report it as usual
			return -options $opts $msg
		}
		if {!$::scope::autoOffsetAbort} {
			tk_messageBox	\
				-default ok	\
				-icon warning	\
				-message "Offset calibration stopped: $msg\nThe offsets were not saved to the device."	\
				-parent .offset	\
				-title "Auto-Calibrate"	\
				-type ok
		}
		return
	}

	set answer [tk_messageBox	\
		-default yes	\
		-message "Offset calibration complete.  Would you like to save the values?"	\
		-parent .autoOffset	\
		-title "Calibration Complete"	\
		-type yesno]
	
	destroy .autoOffset	
	update
	
	if {$answer == "yes"} {
		scope::saveOffsets
	}
}

proc scope::calculateAverage {channel} {

	#Captures requested earlier (scope mode, timebase or range changes) may still be on their way;
	#without this the "last of 5" capture could belong to an earlier offset
	scope::drainCaptures

	for {set i 0} {$i < 5} {incr i} {
		#Wait for the data to arrive from the scope, but not forever: a lost capture (or a closed
		#calibration window) used to leave the calibration hanging.  One retry, then give up.
		set received 0
		for {set try 0} {($try < 2) && !$received} {incr try} {
			#Capture one waveform
			trigger::singleShotReset
			trigger::manualTrigger
			#Capture time plus 3 s margin
			set limit [expr {round(1000.0*$scope::sampleDepth*[timebase::getSamplingPeriod]) + 3000}]
			set timer [after $limit {set scope::scopeOffsetData timeout}]
			vwait scope::scopeOffsetData
			after cancel $timer
			if {$::scope::autoOffsetAbort} {
				error "Offset calibration was cancelled." "" OFFSETCAL
			}
			set received [expr {$scope::scopeOffsetData ne "timeout"}]
		}
		if {!$received} {
			error "No data was received from the scope." "" OFFSETCAL
		}
	}

	if {$channel == "A"} {
		set data [lindex $scope::scopeData 0]
	} else {
		set data [lindex $scope::scopeData 1]
	}
	
	set average 0
	for {set i 0} {$i < 1024} {incr i} {
		set average [expr {$average+[lindex $data $i]}]
	}
	set average [expr {round($average/1024.0)}]

	return $average

}

proc scope::offsetAdjustment {channel newValue} {
	
	set offset [expr {2047+$newValue}]

	if {($channel=="A") || ($channel=="a")} {
		sendCommand "o A $offset"
		if {$scope::offsetARange == "High Range (500mV - 5V)"} {
			set scope::offsetAHigh $newValue 
		} else {
			set scope::offsetALow $newValue
		}
	} else {
		sendCommand "o B $offset"
		if {$scope::offsetBRange == "High Range (500mV - 5V)"} {
			set scope::offsetBHigh $newValue 
		} else {
			set scope::offsetBLow $newValue
		}
	}

	scope::saveOffsetToArray

}

proc scope::selectOffsetRange {channel} {

	if {$channel == "A"} {
		if {$scope::offsetARange == "High Range (500mV - 5V)"} {
			set offset $scope::offsetAHigh
			set vertical::verticalIndexA 5
		} else {
			set offset $scope::offsetALow
			set vertical::verticalIndexA 1
		}
		.offset.controlsA.aOffset set $offset
		vertical::updateIndicator .scope.verticalA A
		vertical::updateVertical
		#updateVertical sends the offset including the ground-marker shift; calibration works on the
		#plain offset, and the slider's -command does not run when its value is unchanged
		scope::offsetAdjustment A $offset
	} else {
		if {$scope::offsetBRange == "High Range (500mV - 5V)"} {
			set offset $scope::offsetBHigh
			set vertical::verticalIndexB 5
		} else {
			set offset $scope::offsetBLow
			set vertical::verticalIndexB 1
		}
		.offset.controlsB.bOffset set $offset
		vertical::updateIndicator .scope.verticalB B
		vertical::updateVertical
		scope::offsetAdjustment B $offset
	}
}

# scope::drainCaptures
#
# Waits until every capture request already sent has been answered (at most one capture time plus
# 1 s; the device does not answer every request), so the next reply belongs to the next request.
# Calibration runs in single-shot mode, so a manual trigger completes a request still waiting.
proc scope::drainCaptures {} {
	after cancel $scope::acquireId
	if {$scope::pendingCaptures > 0} {
		trigger::manualTrigger
		set limit [expr {round(1000.0*$scope::sampleDepth*[timebase::getSamplingPeriod]) + 1000}]
		set timer [after $limit {set scope::pendingCaptures 0}]
		while {$scope::pendingCaptures > 0} {vwait scope::pendingCaptures}
		after cancel $timer
	}
}

# scope::restoreShift
#
# Calibration sends plain offsets (without the ground-marker shift).  Put the shift back when it
# ends, otherwise the trace stays displaced until the user touches a control.
proc scope::restoreShift {} {
	vertical::updateShift A $cursor::chAGndVoltage
	vertical::updateShift B $cursor::chBGndVoltage
}

proc scope::zeroOffset {channel} {

	set minValue -300
	set maxValue 300
	
	#Hunt down the correct offset
	for {set i 0} {$i <10} {incr i} {
	
		puts "Iteration $i"
		puts "Max $maxValue Min $minValue"
		
		set testOffset [expr {($maxValue-$minValue)/2+$minValue}]
		puts "Testing offset $testOffset"
		if {$channel == "A"} {
			.offset.controlsA.aOffset set $testOffset
		} else {
			.offset.controlsB.bOffset set $testOffset
		}
		#A slider "set" only runs its -command when the value changes, and then only later (at idle):
		#send the offset now, so the captures below are taken with this test value
		scope::offsetAdjustment $channel $testOffset

		set measuredOffset [scope::calculateAverage $channel]
		puts "Measured $measuredOffset"
		
		if {$measuredOffset == 1023} {
			break
		}
		
		if {$measuredOffset > 1023} {
			set maxValue $testOffset
		} else {
			set minValue $testOffset
		}
		update
	}

}