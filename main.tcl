#File: main.tcl
#Syscomp Unified CircuitGear Graphic User Interface
#JG

set softwareVersion "2.16 (BOFFIN mod)"

#Copyright 2014-2016 Syscomp Electronic Design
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

#Procedure Index - main.tcl
#	showAbout
#	initializeCGR
#	showManual
#	showChangeLog

#Non-volatile addresses for saving parameters to the device (DO NOT CHANGE THESE, EVER)
set nvmAddressOffsets 0
set nvmAddressVertical 128
set nvmAddressShifts 256
set nvmAddressWaveOffset 384
#Note wave offset uses 384 through 415
set nvmAddressWaveOffsetValue 400
set nvmAddressSignature 416
set nvmAddressFrequency 512
set nvmAddressSigVoltage 528
set nvmAddressSigCurrent 544

#Folder location for GUI Images
set images "./Images"
set icons "./Icons"

#Critical Packages
#Img package required for screen captures
package require Img
#BWidget package used for comboboxes
package require BWidget
#TKtable package used for table widgets
package require Tktable

# IS addition
#package require csv

#Status Indicator
for {set i 0} {$i < 15} {incr i} {
	set statusImage($i) [image create photo -file "$images/Connection$i.png"]
}
set statusState 0

set scopeAnimateIndex 0
set netAnimateIndex 0
set sigAnimateIndex 0

#Scope Mode Icon
for {set i 0} {$i < 14} {incr i} {
	set scopeIcon($i) [image create photo -file "$icons/Scope/Scope$i.png"]
}

#Network Analyzer Icon
for {set i 0} {$i < 16} {incr i} {
	set netIcon($i) [image create photo -file "$icons/NetworkAnalyzer/NetworkAnalyzer$i.png"]
}

#Signature Analyzer Icon
for {set i 0} {$i < 15} {incr i} {
	set sigIcon($i) [image create photo -file "$icons/Signature/Signature$i.png"]
}


#Debug level for printing messages to the console
set debugLevel 0

#Operating Mode
set opMode "CircuitGear"

#Figure out which operating system we're running on
set osType $tcl_platform(platform)
if {$osType == "unix"} {
	if {[exec uname] == "Darwin"} {set osType "Darwin"}
}

set deviceType unknown

#---=== Core Includes ===----
source usbSerial.tcl
source scope.tcl
source dialog.tcl
source display.tcl
source cursors.tcl
source vertical.tcl
source recorder.tcl
source timebase.tcl
source trigger.tcl
source waveform.tcl
source digio.tcl
source firmware.tcl
source netalyzer.tcl
source interpolation.tcl


#Bring public commands into the global namespace
namespace import ::usbSerial::*

#---=== Core Procedures ===---

# showAbout
#
# Displays the about dialog box with software version and firmware revision from the device.
proc showAbout {} {
	set firmware $usbSerial::firmwareIdent
	#Patched CGM-101 firmware (usbSerial::queryFirmwarePatch in CGRMINI.tcl)
	if {($::deviceType eq "mini") && [info exists usbSerial::patchQuery] && ($usbSerial::serialStatus eq "Connected")} {
		if {$usbSerial::firmwarePatch ne ""} {
			append firmware "\nFirmware patches: $usbSerial::firmwarePatch"
		} else {
			append firmware "\nFirmware patches: none reported"
		}
	}
	tk_messageBox	\
		-message "Syscomp Electronic Design Ltd.\nCircuitGear GUI Version $::softwareVersion\n$firmware\nwww.syscompdesign.com"	\
		-default ok	\
		-icon info	\
		-title "About"
}


# initializeCGR
#
# Initializes the hardware on startup.  This procedure sends all the necessary commands to the hardware
# to ensure that it comes up in a predictable state.
proc initializeCGR {} {

	fconfigure $::portHandle -translation {binary lf}
	
	#Calibration reads start afresh on every connect (see cal::readEepromByte)
	set cal::eepromFailed 0
	
	#Initialize device components
	wave::initWave
	
	#Start sampling the digital inputs every 500ms on the MK2
	if {$::deviceType == "mk2"} {
		sendCommand "d 15625"
	}
	
	#Turn off strip chart mode, in case it is enabled
	sendCommand "X"

	#Which firmware patches the device has (CGRMINI.tcl): before any capture is requested
	if {$::deviceType == "mini"} {
		usbSerial::queryFirmwarePatch
	}
	#Quiet arming tick box: shown (and its state sent) only for firmware that has it
	trigger::updateQuietArming

	#Read vertical scale calibration from the device
	cal::readConfig
	
	#Read frequency calibration from the device
	wave::readFreqCalibration
	
	#Read signature analyzer voltage and current calibration
	if {$::deviceType=="sig"} {
		sig::restoreCal
	}
	
	#Read the stored offset calibration values from the device
	scope::restoreOffsetCal
	if {($::deviceType=="mini") || ($::deviceType =="sig")} {
		trigger::restoreOffsetCal
	}
	#Add calibration commands to the "Tools" menu only once, initializeCGR runs again on every reconnect
	set addCalMenus [expr {![info exists ::calMenusAdded]}]
	set ::calMenusAdded 1
	#Add offset calibration command to "Tools" menu
	if {$addCalMenus} {
		.menubar.tools.toolsMenu add command	\
			-label "Calibrate Scope Offsets"	\
			-command scope::showOffsetCal
	}

	#Read the stored shift calibration values from the device
	if {$::deviceType=="mk2"} {
		scope::restoreShiftCal
		#Add shift calibration command to the tools menu
		if {$addCalMenus} {
			.menubar.tools.toolsMenu add separator
			.menubar.tools.toolsMenu add command	\
				-label "Calibrate Scope Shift"	\
				-command scope::showShiftCal
		}
	}
	
	#Update the vertical scale settings in the hardware to match the GUI
	vertical::updateVertical
	
	#Set AC/DC coupling for both channels
	vertical::updateCoupling .scope.verticalA A
	vertical::updateCoupling .scope.verticalB B
	
	#Set the shift voltages to their initial values
	vertical::updateShift A 0
	update
	vertical::updateShift B 0
	update
	
	#Initialize the timebase & sampling settings.  In strip chart mode that would reset the recorder
	#and erase a recording kept when the connection dropped; the sample period is sent by Start,
	#so only the shifts are needed (adjustTimebase sends them in the other modes).
	if {$timebase::timebaseMode eq "strip"} {
		vertical::updateShift A $cursor::chAGndVoltage
		vertical::updateShift B $cursor::chBGndVoltage
	} else {
		timebase::adjustTimebase update
	}

	#Initialize the trigger mode (auto)
	trigger::selectTriggerMode

	#Set up the trigger level
	trigger::updateTriggerLevel
	#Update the trigger hysteresis levels
	sendCommand "H $trigger::triggerLow $trigger::triggerHigh"
	
	#Trigger Calibration (CGR-MINI and Signature Analyzer only)
	if {$addCalMenus && (($::deviceType=="mini") || ($::deviceType=="sig"))} {
		.menubar.tools.toolsMenu add separator
		.menubar.tools.toolsMenu add command	\
			-label "Calibrate Trigger Offsets"	\
			-command trigger::showOffsetCal
	}

	#Initialize waveform generator controls
	set wavePath [wave::getWavePath]
	wave::adjustAmplitude [$wavePath.amp.ampSlider get]
	wave::adjustOffset [$wavePath.off.offSlider get]
	#Frequency: the default on the first connection; after a reconnect (the device restarts with
	#its own default) re-send the frequency the GUI shows.  "freqSlider set" alone sent nothing
	#when the slider was already there, e.g. after a typed frequency or Load Settings.
	set reconnect [info exists ::waveFrequencyInitialized]
	if {!$reconnect} {
		set ::waveFrequencyInitialized 1
		$wavePath.freq.freqSlider set 171
		update idletasks
	}
	set shownWaveform $wave::currentWaveform
	wave::sendFrequency $wave::waveFrequency
	$wavePath.wave.sine invoke
	$wavePath.wave.sine invoke
	#After a reconnect, the waveform the generator window showed (e.g. a Precise Sine table, which
	#the device has lost): forcing the built-in sine at the precise frequency spoiled THD
	#measurements without any sign of it
	if {$reconnect && ($shownWaveform ne "sine")} {
		set wave::currentWaveform $shownWaveform
		wave::resendGenerator
	}

	#Digital outputs and pulse output as the GUI shows them (they were only sent when clicked,
	#so after a reconnect or Load Settings the device kept its defaults)
	digio::updateDigio
	if {$digio::frequencyDisplay ne "? Hz"} {
		digio::updatePWM
	}
	
	#USB Voltage Reading
	if {$::deviceType=="mk2"} {
		grid .menubar.usbVoltage -row 0 -column 8 -sticky w -padx 10
		#Get the USB Voltage
		sendCommand V
	} elseif {$::deviceType=="sig"} {
		grid .menubar.usbVoltage -row 0 -column 8 -sticky w -padx 2
		grid .menubar.wallVoltage -row 0 -column 9 -sticky w -padx 2
		#Get the USB Voltage
		sendCommand V
	}
	
	#PWM Frequency Limit
	if {$::deviceType=="mk2"} {
		set digio::maxFrequencyLimit $digio::mk2MaxFrequencyLimit
	}
	
	#Trigger Out Pulse Width (1 ms)
	if {$::deviceType=="mk2"} {
		sendCommand "J 255 99 192"
	}
	
	#Waveform offset zeroing
	#if {$::deviceType=="mk2"} {
		wave::restoreZeroOffset
	#}
	
	#Signature Analyzer Scope Mode
	if {$::deviceType == "sig"} {
		grid .modes.sig -row 0 -column 2 -padx 10 -pady 5
		#sig::scopeMode
		
		#set ::opMode "Signature"
		#net::toggleOpMode
	}
	
	#Waveform trigger controls
	if {$::deviceType == "mk2"} {
		wave::selectWaveTriggerMode
		wave::selectWaveOutputMode
		wave::selectTriggerSource
		wave::updateOnCycles
		wave::updateOffCycles
		wave::updateRepeatCycles
	}
	
	if {$cal::eepromFailed} {
		tk_messageBox	\
			-icon warning	\
			-title "Calibration"	\
			-parent .	\
			-message "The device did not answer while its calibration was being read.\nDefault calibration values are used. Reconnect to try again."
	}
	
	#Start acquiring, in the mode the GUI is in (after a reconnect that can be scan or strip chart
	#mode).  Scan mode restarts by itself; a strip chart recording waits for the user's Start button.
	if {$timebase::timebaseMode eq "normal"} {
		scope::acquireWaveform
	} elseif {$timebase::timebaseMode eq "scan"} {
		scope::startStripChart
	}

	#Watch for lost capture replies (one watchdog for the whole session, initializeCGR runs again on reconnect)
	if {![info exists ::watchdogStarted]} {
		set ::watchdogStarted 1
		after 500 scope::watchdog
	}

}

# showManual
#
# Displays the device manual (PDF).  This procedure uses the operating system to open
# the PDF manual.
proc showManual {} {

	#Get the directory we are running in
	set scriptPath [file dirname [info script]]
	
	#Determine which operating system we are using - Windows or Linux/Mac
	if {$::osType=="windows"} {
		if {$::deviceType=="mini"} {
			#Open the manual from the documentation directory if this is a full install
			if {[file exists "$scriptPath/../Documentation/CGM101-manual.pdf"]} {
				puts "Launching manual from Documenation directory"
				eval exec [auto_execok start] \"\" [list "$scriptPath/../Documentation/CGM101-manual.pdf"]
			} else {
				#Open the manual from the source code directory
				puts "Launcing manual from Source directory"
				eval exec [auto_execok start] \"\" [list "CGM101-manual.pdf"]
			}
		} elseif {$::deviceType=="sig"} {
			if {[file exists "$scriptPath/../Documentation/SIG101-manual.pdf"]} {
				puts "Launching manual from Documenation directory"
				eval exec [auto_execok start] \"\" [list "$scriptPath/../Documentation/SIG101-manual.pdf"]
			} else {
				#Open the manual from the source code directory
				puts "Launcing manual from Source directory"
				eval exec [auto_execok start] \"\" [list "SIG101-manual.pdf"]
			}
		} else {
			#Open the manual from the documentation directory if this is a full install
			if {[file exists "$scriptPath/../Documentation/CGR-201-Manual.pdf"]} {
				puts "Launching manual from Documenation directory"
				eval exec [auto_execok start] \"\" [list "$scriptPath/../Documentation/CGR-201-Manual.pdf"]
			} else {
				#Open the manual from the source code directory
				puts "Launcing manual from Source directory"
				eval exec [auto_execok start] \"\" [list "CGR-201-Manual.pdf"]
			}
		}
		
	} else {
		if {$::deviceType=="mini"} {
			#Linux - use the "see" command to have the OS pick the best application to open the PDF
			eval exec open [list "CGM101-manual.pdf"]
		} else {
			#Linux - use the "see" command to have the OS pick the best application to open the PDF
			eval exec see [list "CGR-201-Manual.pdf"]
		}
		
	}
}

# showChangeLog
#
# Displays the change log in a separate window with appropriate window dressings (scroll bars, etc)
proc showChangeLog {} {

	#Make sure the change log isn't already open
	if {[winfo exists .changeLog]} {
		raise .changeLog
		focus .changeLog
		return
	}
	
	#Create a new window to hold the log
	toplevel .changeLog
	wm title .changeLog "CGM-101 Change Log"
	
	#Open the change log and read it
	set fileId [open "Changes.txt" r]
	set changeData [read $fileId]
	close $fileId
	
	#Build widgets to display the log
	text .changeLog.log	\
		-width 80	\
		-yscrollcommand ".changeLog.scrollVert set"	\
		-xscrollcommand ".changeLog.scrollHor set"	\
		-wrap none
		
	.changeLog.log insert end $changeData
	.changeLog.log configure -state disabled
	
	scrollbar .changeLog.scrollVert	\
		-command ".changeLog.log yview"	\
		-orient vertical
		
	scrollbar .changeLog.scrollHor	\
		-command ".changeLog.log xview"	\
		-orient horizontal
		
	grid .changeLog.log -row 0 -column 0 -sticky news
	grid .changeLog.scrollVert -row 0 -column 1 -sticky ns
	grid .changeLog.scrollHor -row 1 -column 0 -sticky we
	grid rowconfigure .changeLog .changeLog.log -weight 1
	grid rowconfigure .changeLog .changeLog.scrollVert -weight 1
	grid columnconfigure .changeLog .changeLog.log -weight 1
	grid columnconfigure .changeLog .changeLog.scrollHor -weight 1
	
}

proc saveSettings {} {

	set types {
		{{Config Files}	{.cfg}}
	}
	
	set settingsFile [tk_getSaveFile -filetypes $types -defaultextension .cfg]

	if {$settingsFile == ""} {return}

	if {[catch {open $settingsFile w} fileId]} {
		tk_messageBox	\
			-message "Unable to write to saved settings file."	\
			-type ok	\
			-icon error
		saveSettings
		return
	}
	
	#Save the vertical and timebase settings.  In the network analyzer the scope's own (kept for
	#the return to the oscilloscope), not the ranges and sample rate of the sweep.
	set indexA $vertical::verticalIndexA
	set indexB $vertical::verticalIndexB
	set timebaseIndex $timebase::timebaseIndex
	#Likewise the generator amplitude: a sweep moves the slider, the user's is kept
	set amplitude $wave::amplitude
	#And the trigger mode: the analyzer sets Single-Shot, a sweep Auto
	set triggerMode $trigger::triggerMode
	if {($::opMode in {Netalyzer Impedance}) && [info exists ::net::scopeSettingsBefore]} {
		lassign $::net::scopeSettingsBefore couplingA couplingB indexA indexB timebaseIndex savedAmplitude \
			savedTriggerMode
		if {$savedAmplitude ne ""} {set amplitude $savedAmplitude}
		if {$savedTriggerMode in $trigger::triggerModes} {set triggerMode $savedTriggerMode}
	}
	puts $fileId $indexA
	puts $fileId $indexB
	puts $fileId $vertical::scopeProbeA
	puts $fileId $vertical::scopeProbeB

	#Save the timebase settings
	puts $fileId $timebaseIndex
	
	#Save trigger settings
	puts $fileId $triggerMode
	puts $fileId $trigger::triggerSlope
	puts $fileId $trigger::triggerSource
	
	#Save waveform generator frequency
	puts $fileId $wave::waveFrequency
	
	#Save waveform generator amplitude
	puts $fileId $amplitude
	
	#Save waveform generator offset
	puts $fileId $wave::offset
	
	#Save current waveform file name
	puts $fileId $wave::currentWaveform
	
	#Save waveform generator frequency slider mode
	puts $fileId $wave::sliderMode
	
	#Save the state of the digital outputs
	puts $fileId $digio::digout(0)
	puts $fileId $digio::digout(1)
	puts $fileId $digio::digout(2)
	puts $fileId $digio::digout(3)
	puts $fileId $digio::digout(4)
	puts $fileId $digio::digout(5)
	puts $fileId $digio::digout(6)
	puts $fileId $digio::digout(7)

	#Save the pwm settings
	puts $fileId $digio::pwmDuty
	puts $fileId $digio::frequencyPosition
	
	#Save cursor settings
	if {$trigger::triggerSource == "A"} {
		puts $fileId [expr {$cursor::trigPos-$cursor::chAGndPos}]
	} else {
		puts $fileId [expr {$cursor::trigPos-$cursor::chBGndPos}]
	}
	puts $fileId $cursor::chAGndPos
	puts $fileId $cursor::chBGndPos

	#Save the probe settings
	puts $fileId $vertical::scopeProbeA
	puts $fileId $vertical::scopeProbeB
	
	#Save VNA settings (from bode.cfg if the network analyzer hasn't been opened yet)
	net::loadSweepSettingsOnce
	puts $fileId $net::startValuePow
	puts $fileId $net::startFrequency
	
	puts $fileId $net::endValuePow
	puts $fileId $net::endFrequency
	
	puts $fileId $net::frequencyStepMode
	puts $fileId $net::frequencyLogStep
	puts $fileId $net::frequencyLinStep
	
	puts $fileId $net::maxAmplitude

	#Pulse output frequency and the slider range (lines 37-39, added in 2.16; older files end
	#above).  The slider position alone lost a typed frequency and a changed min/max.
	puts $fileId $digio::pwmFrequency
	puts $fileId $digio::minFrequency
	puts $fileId $digio::maxFrequency

	close $fileId
	
}

proc loadSettings {} {

	set types {
		{{Config Files}	{.cfg}}
	}
	
	set settingsFile [tk_getOpenFile -filetypes $types]
	if {$settingsFile == ""} {
		return
	}
	
	#Open the file for reading
	if {[catch {open $settingsFile r}  fileId]} {
		tk_messageBox	\
			-message "Unable to open settings file."	\
			-type ok	\
			-icon warning
		return
	}
	
	#Read out all settings from the file
	set settings {}
	while {[gets $fileId line] >= 0} {
		lappend settings $line
	}
	close $fileId

	#Reject files that are not complete settings files before changing anything
	if {[llength $settings] < 36} {
		tk_messageBox	\
			-message "Settings file is incomplete or not a CircuitGear settings file."	\
			-type ok	\
			-icon warning
		return
	}

	#Check every value before changing anything: a bad value used to stop the load halfway with an
	#error, leaving some settings from the file applied and the rest not
	set problem [settingsProblem $settings]
	if {$problem ne ""} {
		tk_messageBox	\
			-message "The settings file was not loaded: $problem\nNo settings were changed."	\
			-title "Load Settings"	\
			-type ok	\
			-icon warning
		return
	}
	#In the network analyzer: go back to the oscilloscope, load there, and open the analyzer again.
	#The analyzer puts the scope's settings from before it back when it is left, which undid the
	#ranges and timebase loaded in the analyzer (while the loaded probe factors stayed).
	set returnTo ""
	if {$::opMode in {Netalyzer Impedance}} {
		if {$net::analyzeEnable} {
			tk_messageBox	\
				-message "Stop the sweep before loading settings.\nNo settings were changed."	\
				-title "Load Settings"	\
				-type ok	\
				-icon warning
			return
		}
		set returnTo $::opMode
		#Leaving the analyzer clears the sweep and hides the reference curves: keep them for the
		#return (they were lost on every Load Settings in the analyzer)
		set keepNet {}
		foreach v {xFreq yMag yPhase quality referenceEnabled referenceEnabled0 referenceEnabled1
				referenceEnabled2 referenceEnabled3} {
			lappend keepNet $v [set ::net::$v]
		}
		set ::opMode CircuitGear
		net::toggleOpMode
	}

	#The sweep settings now come from this file, not from bode.cfg when the network analyzer is first
	#opened.  bode.cfg is read first, for a maximum amplitude of 0 (see below).
	net::loadSweepSettingsOnce

	#Restore vertical settings
	set vertical::verticalIndexA [lindex $settings 0]
	set vertical::verticalIndexB [lindex $settings 1]
	vertical::adjustVertical .scope.verticalA A update
	vertical::adjustVertical .scope.verticalB B update
	cursor::measureVoltageCursors
	set vertical::probeA [lindex $settings 2]
	set vertical::probeB [lindex $settings 3]
	
	#Restore timebase setting.  Not in strip chart mode: there the timebase is not used (the sample
	#period is), and the update stopped and erased the recording without asking.
	if {$timebase::timebaseMode ne "strip"} {
		set timebase::newTimebaseIndex [lindex $settings 4]
		timebase::adjustTimebase update
	} else {
		puts "Load Settings: strip chart mode, timebase from the file not applied"
	}

	#Restore trigger settings
	set trigger::triggerMode [lindex $settings 5]
	set trigger::triggerSlope [lindex $settings 6]
	set trigger::triggerSource [lindex $settings 7]
	trigger::selectTriggerMode

	#Restore waveform generator frequency
	set wave::waveFrequency [lindex $settings 8]
	wave::sendFrequency $wave::waveFrequency
	set wave::frequencyDisplay "$wave::waveFrequency Hz"
	
	#Restore waveform generator amplitude and offset.  Setting a slider only sends its value when
	#the value changes and its window is shown, so send them directly (the slider clamps the value)
	[wave::getWavePath].amp.ampSlider set [lindex $settings 9]
	wave::adjustAmplitude [[wave::getWavePath].amp.ampSlider get]
	
	[wave::getWavePath].off.offSlider set [lindex $settings 10]
	wave::adjustOffset [[wave::getWavePath].off.offSlider get]
	
	#Restore current waveform
	switch -glob -- [lindex $settings 11] {
		"file:*" {
			#A waveform file sent with Load Custom or Noise: send it again if it is still there
			set waveFile [string range [lindex $settings 11] 5 end]
			if {[file readable $waveFile]} {
				wave::programWaveform $waveFile
			} else {
				tk_messageBox	\
					-message "The waveform file of these settings was not found:\n$waveFile\nThe generator waveform was not changed."	\
					-title "Load Settings"	\
					-type ok	\
					-icon warning
			}
		} "sine" {
			[wave::getWavePath].wave.sine invoke
		} "square" {
			[wave::getWavePath].wave.square invoke
		} "triangle" {
			[wave::getWavePath].wave.triangle invoke
		} "sawtooth" {
			[wave::getWavePath].wave.sawtooth invoke
		} "stored" - "custom" {
			[wave::getWavePath].wave.custom invoke
		}
	}
	
	#Restore waveform generator frequency slider mode
	set wave::sliderMode [lindex $settings 12]
	
	#Restore digital outputs (toggleOutBit flips the current state, so only toggle bits that differ)
	for {set i 0} {$i < 8} {incr i} {
		if {([lindex $settings [expr {13+$i}]] ? 1 : 0) != $digio::digout($i)} {
			digio::toggleOutBit $i
		}
	}

	#Restore PWM settings
	set digio::pwmDuty [lindex $settings 21]
	#The slider range first (files from 2.16 on), as the slider position is read within it
	if {[llength $settings] >= 39} {
		set digio::minFrequency [format "%.1f" [lindex $settings 37]]
		set digio::maxFrequency [format "%.1f" [lindex $settings 38]]
	}
	#Through the slider variable: "slider set" also runs the slider command at its next redraw
	#(when the window is shown), which recalculated the frequency and overwrote a typed one
	set digio::frequencyPosition [expr {round([lindex $settings 22])}]
	digio::adjustFrequency [[digio::getDigioPath].pwm.freq.slider get]
	#The frequency itself (it may have been typed, away from a slider step)
	if {[llength $settings] >= 39} {
		set digio::pwmFrequency [format "%.1f" [lindex $settings 36]]
		digio::updatePWM
		set digio::frequencyDisplay "$digio::pwmFrequency Hz"
	}
	
	#Restore cursor settings
	#set cursor::trigPos [lindex $settings 23]
	#set cursor::yStart  [expr {($display::yAxisEnd-$display::yAxisStart)/2.0}]
	#cursor::moveTrigger [expr {($display::yAxisEnd-$display::yAxisStart)/2.0 + $cursor::trigPos}]
	#set cursor::chAGndPos [lindex $settings 24]
	#set cursor::yStart [expr {($display::yAxisEnd-$display::yAxisStart)/2.0}]
	#cursor::moveChAGnd $cursor::chAGndPos
	#set cursor::chBGndPos [lindex $settings 25]
	#set cursor::yStart  [expr {($display::yAxisEnd-$display::yAxisStart)/2.0}]
	#cursor::moveChBGnd $cursor::chBGndPos
	
	#Restore the probe settings
	set vertical::scopeProbeA [lindex $settings 26]
	set vertical::scopeProbeB [lindex $settings 27]
	vertical::changeProbe .scope.verticalA A
	vertical::changeProbe .scope.verticalB B
	
	#Restore the VNA settings
	set net::startValuePow [lindex $settings 28]
	set net::startFrequency [lindex $settings 29]
	
	set net::endValuePow [lindex $settings 30]
	set net::endFrequency [lindex $settings 31]
	
	set net::frequencyStepMode [lindex $settings 32]
	set net::frequencyLogStep [lindex $settings 33]
	set net::frequencyLinStep [lindex $settings 34]
	
	#0 % only came from saving before the analyzer had been opened, and makes every sweep refuse to
	#start: keep the current value then
	if {[lindex $settings 35] > 0} {
		set net::maxAmplitude [lindex $settings 35]
	}
	#The sliders follow the frequencies (the stored slider positions could disagree with them)
	set net::startValuePow [expr {log10($net::startFrequency)}]
	set net::endValuePow [expr {log10($net::endFrequency)}]
	net::checkFrequencyRange

	if {$returnTo ne ""} {
		#Drawn by toggleOpMode on the new axis (net::update_xValues places them by frequency)
		foreach {v value} $keepNet {set ::net::$v $value}
		set ::opMode $returnTo
		net::toggleOpMode
	}
}

# settingsProblem
#
# Checks the values of a settings file (a list of its lines, as written by saveSettings).
# Returns "" when all are usable, otherwise a description of the first bad line.
proc settingsProblem {settings} {
	set finite {apply {{v} {expr {[string is double -strict $v] && ($v == $v) && (abs($v) < 1e300)}}}}
	set intIn {apply {{v min max} {expr {[string is integer -strict $v] && ($v >= $min) && ($v <= $max)}}}}
	set maxVertical [expr {[llength $vertical::verticalValues]-1}]
	set maxTimebase [expr {[llength $timebase::validTimebases]-1}]
	set maxEnd [expr {(($::deviceType eq "mini") || ($::deviceType eq "sig")) ? [net::maxEndFrequency] : 1e9}]

	#{line number (from 0), test, what it should be}
	set checks [list \
		{0 {[{*}$intIn $v 0 $maxVertical]} "channel A volts/div index 0-$maxVertical"} \
		{1 {[{*}$intIn $v 0 $maxVertical]} "channel B volts/div index 0-$maxVertical"} \
		{2 {[{*}$finite $v] && (($v == 1) || ($v == 10) || ($v == 100))} "probe 1, 10 or 100"} \
		{3 {[{*}$finite $v] && (($v == 1) || ($v == 10) || ($v == 100))} "probe 1, 10 or 100"} \
		{4 {[{*}$intIn $v 0 $maxTimebase]} "timebase index 0-$maxTimebase"} \
		{5 {$v in $trigger::triggerModes} "trigger mode ([join $trigger::triggerModes {, }])"} \
		{6 {$v in {rising falling}} "trigger slope rising or falling"} \
		{7 {$v in {A B}} "trigger source A or B"} \
		{8 {[{*}$finite $v] && ($v >= $wave::minFrequencyLimit) && ($v <= $wave::maxFrequencyLimit)} "generator frequency $wave::minFrequencyLimit-$wave::maxFrequencyLimit Hz"} \
		{9 {[{*}$finite $v]} "generator amplitude (a number)"} \
		{10 {[{*}$finite $v]} "generator offset (a number)"} \
		{12 {$v in {log linear}} "frequency slider mode log or linear"} \
		{21 {[{*}$finite $v] && ($v >= 0) && ($v <= 99)} "pulse duty cycle 0-99"} \
		{22 {[{*}$finite $v] && ($v >= 1) && ($v <= $digio::freqSliderRange)} "pulse frequency slider position 1-$digio::freqSliderRange"} \
		{26 {[{*}$finite $v] && (($v == 1) || ($v == 10) || ($v == 100))} "probe 1, 10 or 100"} \
		{27 {[{*}$finite $v] && (($v == 1) || ($v == 10) || ($v == 100))} "probe 1, 10 or 100"} \
		{29 {[{*}$finite $v] && ($v > 0)} "sweep start frequency above 0 Hz"} \
		{31 {[{*}$finite $v] && ($v > 0) && ($v <= $maxEnd)} "sweep end frequency above 0 Hz, at most $maxEnd Hz"} \
		{32 {$v in {log linear}} "sweep step mode log or linear"} \
		{33 {[net::cfgNumberIn $v {*}$net::logStepRange]} "logarithmic step [join $net::logStepRange -]"} \
		{34 {[net::cfgNumberIn $v {*}$net::linStepRange]} "linear step [join $net::linStepRange -] Hz"} \
		{35 {[net::cfgNumberIn $v 0.0 100.0]} "sweep amplitude 0-100 %"} \
	]
	for {set i 13} {$i <= 20} {incr i} {
		lappend checks [list $i {$v in {0 1}} "digital output 0 or 1"]
	}
	#Pulse frequency and slider range: only in files from 2.16 on
	set pulseLines [expr {[llength $settings] >= 39}]
	if {$pulseLines} {
		lappend checks \
			{36 {[{*}$finite $v] && ($v >= $digio::minFrequencyLimit) && ($v <= $digio::maxFrequencyLimit)} "pulse frequency $digio::minFrequencyLimit-$digio::maxFrequencyLimit Hz"} \
			{37 {[{*}$finite $v] && ($v >= $digio::minFrequencyLimit) && ($v <= $digio::maxFrequencyLimit)} "pulse slider minimum $digio::minFrequencyLimit-$digio::maxFrequencyLimit Hz"} \
			{38 {[{*}$finite $v] && ($v >= $digio::minFrequencyLimit) && ($v <= $digio::maxFrequencyLimit)} "pulse slider maximum $digio::minFrequencyLimit-$digio::maxFrequencyLimit Hz"}
	}
	foreach check [lsort -integer -index 0 $checks] {
		lassign $check index test expected
		set v [string trim [lindex $settings $index]]
		if {![expr $test]} {
			return "line [expr {$index+1}] (\"$v\") should be the [subst $expected]."
		}
	}
	if {[lindex $settings 29] >= [lindex $settings 31]} {
		return "the sweep start frequency (line 30) is not below the end frequency (line 32)."
	}
	if {$pulseLines && ([lindex $settings 37] >= [lindex $settings 38])} {
		return "the pulse slider minimum (line 38) is not below the maximum (line 39)."
	}
	return ""
}

proc animateScopeIcon {} {

	showModeTooltip .modes.oscilloscope "CircuitGear Mode\nOscilloscope"

	bind .modes.oscilloscope <Any-Leave>    [list after 1 [list destroy .modes.oscilloscope.tooltip]]
	bind .modes.oscilloscope <Any-KeyPress> [list after 1 [list destroy .modes.oscilloscope.tooltip]]
	bind .modes.oscilloscope <Any-Button>   [list after 1 [list destroy .modes.oscilloscope.tooltip]]

	set ::scopeAnimateIndex 0
	animateScopeService
}

proc animateScopeService {} {
	
	if {$::scopeAnimateIndex < 14} {
		.modes.oscilloscope configure -image $::scopeIcon($::scopeAnimateIndex)
		incr ::scopeAnimateIndex
		after 33 animateScopeService
	}
}

proc animateNetIcon {} {

	showModeTooltip .modes.net "Network Analyzer\nBode Plotter"

	bind .modes.net <Any-Leave>    [list after 1 [list destroy .modes.net.tooltip]]
	bind .modes.net <Any-KeyPress> [list after 1 [list destroy .modes.net.tooltip]]
	bind .modes.net <Any-Button>   [list after 1 [list destroy .modes.net.tooltip]]

	set ::netAnimateIndex 0
	animateNetService
}

proc animateNetService {} {
	if {$::netAnimateIndex < 16} {
		.modes.net configure -image $::netIcon($::netAnimateIndex)
		incr ::netAnimateIndex
		after 33 animateNetService
	}
}

proc animateSigIcon {} {

	showModeTooltip .modes.sig "Signature Analyzer"

	bind .modes.sig <Any-Leave>    [list after 1 [list destroy .modes.sig.tooltip]]
	bind .modes.sig <Any-KeyPress> [list after 1 [list destroy .modes.sig.tooltip]]
	bind .modes.sig <Any-Button>   [list after 1 [list destroy .modes.sig.tooltip]]

	set ::sigAnimateIndex 0
	animateSigService
}

proc animateSigService {} {
	if {$::sigAnimateIndex < 15} {
		.modes.sig configure -image $::sigIcon($::sigAnimateIndex)
		incr ::sigAnimateIndex
		after 33 animateSigService
	}
}

proc showModeTooltip {widget text} {
        global tcl_platform
		
		puts "Entering tooltip"
		
		puts "widget is $widget"
		
        if { [string match $widget* [winfo containing  [winfo pointerx .] [winfo pointery .]] ] == 0  } {
                return
        }

		puts "Widget match"
		
        catch { destroy $widget.tooltip }

        set scrh [winfo screenheight $widget]    ; # 1) flashing window fix
        set scrw [winfo screenwidth $widget]     ; # 1) flashing window fix
        set tooltip [toplevel $widget.tooltip -bd 1 -bg black]
        wm geometry $tooltip +$scrh+$scrw        ; # 1) flashing window fix
        wm overrideredirect $tooltip 1

        if {$tcl_platform(platform) == {windows}} { ; # 3) wm attributes...
                wm attributes $tooltip -topmost 1   ; # 3) assumes...
        }                                           ; # 3) Windows
        pack [label $tooltip.label -bg lightyellow -fg black -text $text -justify center -font {-weight bold -size -12}]

        set width [winfo reqwidth $tooltip.label]
        set height [winfo reqheight $tooltip.label]

        set pointer_below_midline [expr [winfo pointery .] > [expr [winfo screenheight .] / 2.0]]                ; # b.) Is the pointer in the bottom half of the screen?

		set positionX [expr [winfo rootx $widget]]
		set positionY [expr [winfo rooty $widget] + $height + 10]
		
        #set positionX [expr [winfo pointerx .] - round($width / 2.0)]    ; # c.) Tooltip is centred horizontally on pointer.
        #set positionY [expr [winfo pointery .] + 35 * ($pointer_below_midline * -2 + 1) - round($height / 2.0)]  ; # b.) Tooltip is displayed above or below depending on pointer Y position.

        # a.) Ad-hockery: Set positionX so the entire tooltip widget will be displayed.
        # c.) Simplified slightly and modified to handle horizontally-centred tooltips and the left screen edge.
        if  {[expr $positionX + $width] > [winfo screenwidth .]} {
                set positionX [expr [winfo screenwidth .] - $width]
        } elseif {$positionX < 0} {
                set positionX 0
        }

        wm geometry $tooltip [join  "$width x $height + $positionX + $positionY" {}]
        raise $tooltip

        # 2) Kludge: defeat rare artifact by passing mouse over a tooltip to destroy it.
        #bind $widget.tooltip <Any-Enter> {destroy %W}
        #bind $widget.tooltip <Any-Leave> {destroy %W}
 }

#---=== GUI Construction ===---
wm title . "Oscilloscope"
wm resizable . 0 0

#Create the menu bar
frame .menubar -relief raised -borderwidth 1

#Create the drop down menus

#File Menu
menubutton .menubar.file	\
	-text "File"		\
	-menu .menubar.file.filemenu
menu .menubar.file.filemenu -tearoff 0
.menubar.file.filemenu add command	\
	-label "Save Settings"	\
	-command saveSettings
.menubar.file.filemenu add command 	\
	-label "Load Settings"	\
	-command loadSettings
.menubar.file.filemenu add separator
.menubar.file.filemenu add command	\
	-label "Exit"	\
	-command {destroy .}

#View Menu
menubutton .menubar.scopeView \
	-text "View"	\
	-menu .menubar.scopeView.viewMenu
menu .menubar.scopeView.viewMenu -tearoff 0
if {$osType == "windows"} {
	.menubar.scopeView.viewMenu add command	\
		-label "Debug Console"	\
		-command {console show}
	.menubar.scopeView.viewMenu add separator
}
#Color Options
.menubar.scopeView.viewMenu add command	\
	-label "Color Options"	\
	-command display::showColorOptions
.menubar.scopeView.viewMenu add separator
#XY Mode selector
.menubar.scopeView.viewMenu add check	\
	-label "XY Mode"	\
	-variable display::xyEnable	\
	-command display::toggleXYMode
#Cursors
cursor::addCursorMenu
#Sin(x)/x interpolation of the traces (interpolation.tcl); the last setting is kept in view.cfg
#(display::interpolationChanged writes it), off without that file
set ::interpEnable [display::loadViewSettings]
.menubar.scopeView.viewMenu add separator
.menubar.scopeView.viewMenu add check	\
	-label "Sin(x)/x Interpolation"	\
	-variable ::interpEnable	\
	-command display::interpolationChanged

#Tools Menu
menubutton .menubar.tools	\
	-text "Tools"	\
	-menu .menubar.tools.toolsMenu
menu .menubar.tools.toolsMenu -tearoff 0
#WaveMaker command
.menubar.tools.toolsMenu add command	\
	-label "WaveMaker Waveform Editor"	\
	-command waveMaker::showWaveMaker
.menubar.tools.toolsMenu add separator
.menubar.tools.toolsMenu add command	\
	-label "Calibrate Waveform Generator"	\
	-command wave::waveCal
.menubar.tools.toolsMenu add separator

#Hardware Menu
menubutton .menubar.hardware	\
	-text "Hardware"	\
	-menu .menubar.hardware.hardwareMenu
menu .menubar.hardware.hardwareMenu	-tearoff 0
.menubar.hardware.hardwareMenu add command	\
	-label "Connect..."	\
	-command ::usbSerial::openSerialPort
#.menubar.hardware.hardwareMenu add separator

#Selector for CircuitGear Mode
#.menubar.hardware.hardwareMenu add check	\
#	-label "CircuitGear Mode"	\
#	-variable opMode			\
#	-onvalue "CircuitGear"		\
#	-command net::toggleOpMode
#Selector for Network Analyzer Mode
#.menubar.hardware.hardwareMenu add check	\
#	-label "Network Analyzer Mode"	\
#	-variable opMode			\
#	-onvalue "Netalyzer"		\
#	-command net::toggleOpMode
#Selector for Signature Analyzer Mode
#.menubar.hardware.hardwareMenu add check	\
#	-label "Signature Analyzer Mode"	\
#	-variable opMode	\
#	-onvalue "Signature"	\
#	-command net::toggleOpMode
#Selector for Impedance Analyzer Mode
#.menubar.hardware.hardwareMenu add check	\
#	-label "Impedance Analyser Mode"	\
#	-variable opMode	\
#	-onvalue "Impedance"	\
#	-command net::toggleOpMode

#Help Menu
menubutton .menubar.help	\
	-text "Help"		\
	-menu .menubar.help.helpMenu
menu .menubar.help.helpMenu -tearoff 0
.menubar.help.helpMenu add command	\
	-label "About"	\
	-command showAbout
.menubar.help.helpMenu add separator
.menubar.help.helpMenu add command	\
	-label "Manual (pdf)"	\
	-command showManual
.menubar.help.helpMenu add separator
.menubar.help.helpMenu add command	\
	-label "Change Log"	\
	-command showChangeLog
.menubar.help.helpMenu add separator
.menubar.help.helpMenu add command	\
	-label "Firmware Upgrade..."	\
	-command {firmware::showFirmware 1}
.menubar.help.helpMenu add separator

#Label for USB Voltage
label .menubar.usbVoltage	\
	-text "USB Voltage: -.--V"

#Label for 12V Wall Adapter Voltage
label .menubar.wallVoltage	\
	-text "12V Input: -.--V"


#Create an indicator for the status of the serial-usb connection
label .menubar.serialPortStatus	\
	-textvariable ::usbSerial::serialStatus	\
	-background red

#Place the menus on the menubar
grid .menubar.file -row 0 -column 0 -sticky w
grid .menubar.scopeView -row 0 -column 1 -sticky w
grid .menubar.tools -row 0 -column 2 -sticky w
grid .menubar.hardware -row 0 -column 3 -sticky w
grid .menubar.help -row 0 -column 4 -sticky w
grid .menubar.serialPortStatus -row 0 -column 6 -sticky w -padx 10


#Row at the top of the window holding the mode controls and, in network analyzer mode,
#the reference plot buttons (net::buildRefButtons).  Created before them so they stack above it.
frame .topRow

#Frame for mode controls

labelframe .modes	\
	-text "Hardware Mode"	\
	-relief groove	\
	-borderwidth 2

button .modes.oscilloscope	\
	-image $scopeIcon(13)	\
	-command {set opMode "CircuitGear";net::toggleOpMode}
bind .modes.oscilloscope <Enter> {animateScopeIcon}

button .modes.net	\
	-image $netIcon(15)	\
	-command {set opMode "Netalyzer";net::toggleOpMode}
bind .modes.net <Enter> {animateNetIcon}

button .modes.sig	\
	-image $sigIcon(14)	\
	-command {set opMode "Signature";net::toggleOpMode}
bind .modes.sig <Enter> {animateSigIcon}

grid .modes.oscilloscope -row 0 -column 0 -padx 10 -pady 5
grid .modes.net -row 0 -column 1 -padx 10 -pady 5

#grid .modes.sig -row 0 -column 2 -padx 10 -pady 5

#Build the Oscilloscope
scope::buildScope

#Build the Waveform Generator
toplevel .wave
wm title .wave "Waveform Generator"
wm resizable .wave 0 0
wm protocol .wave WM_DELETE_WINDOW {
	wm iconify .wave
}
wave::setWavePath .wave
wave::buildWave

#Build the Digital I/O Controls
toplevel .digio
wm title .digio "Digital I/O"
wm resizable .digio 0 0
wm protocol .digio WM_DELETE_WINDOW {
	wm iconify .digio
}
digio::setDigioPath .digio
digio::buildDigio

#Connection Animation
label .connection	\
	-image $statusImage(0)

#Place the major Frames
grid .menubar -row 0 -column 0 -sticky w
grid .connection -row 0 -column 1 -sticky e
grid .modes -in .topRow -row 0 -column 0 -sticky nsw -padx 2 -pady 2
grid .topRow -row 1 -column 0 -columnspan 2 -sticky w
grid .scope -row 2 -column 0 -columnspan 2

#Center the window on the screen
update
set width [winfo width .]
set height [winfo height .]
set screenWidth [winfo screenwidth .]
set screenHeight [winfo screenheight .]
set x 50
set y 25
set newGeo "+$x"
append newGeo "+$y"
wm geometry . $newGeo
#Digital I/O
set x 50
set y [expr {25+$height+30}]
set newGeo "+$x"
append newGeo "+$y"
wm geometry .digio $newGeo
#Waveform window
set x [expr {50+$width+30}]
set y 25
set newGeo "+$x"
append newGeo "+$y"
wm geometry .wave $newGeo

display::readColorSettings

#Add-ons
source wavemaker.tcl
source FFT.tcl
source thd.tcl
source distortion.tcl
source distortionGui.tcl
source automeasure.tcl
source math.tcl
source export.tcl
source is_importreference.tcl
source updateCheck.tcl
source persist.tcl
source calibration.tcl
source tooltip.tcl
source average.tcl
source signature.tcl

#Open a connection to the device
usbSerial::getStoredPort
usbSerial::openSerialPort

