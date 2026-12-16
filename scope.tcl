#File: scope.tcl
#Syscomp CircuitGear Mini Oscilloscope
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

#Procedure Index - scope.tcl
#	scope::buildScope
#	scope::processData
#	scope::acquireWaveform
#	scope::saveOffset
#	scope::restoreOffsetCal
#	scope::showOffsetCal
#	scope::startStripChart
#	scope::resetStripChart
#	scope::stopStripChart
#	scope::stripChartSample
#	scope::getStripSample

namespace eval scope {

#Multi-Dimensional array to hold samples from the scope
set scopeData {}

#Offset calibration values
set aLowOffsets {0 0 0 0 0 0 0}
set aHighOffsets {0 0 0 0 0 0 0}
set bLowOffsets {0 0 0 0 0 0 0}
set bHighOffsets {0 0 0 0 0 0 0}
set offsetA 0
set offsetALow 0
set offsetAHigh 0
set offsetB 0
set offsetBLow 0
set offsetBHigh 0
set offsetARange {}
set offsetBRange {}
set autoOffsetStatus ""
set autoOffsetProgress 0
set saveOffsetProgress 0

#Strip chart array and pointers
set stripData {}
set stripSample 0
set stripStart ""
set writeToDiskThreshold 100
set nextWriteToDisk $writeToDiskThreshold
set stripChartEnabled 0
set stripDataFile "stripChart.dat"
set samplesOnDisk 0
set stripPollId ""

#Scope offset calibration
set scopeOffsetCalibrationInProgress 0
set scopeOffsetData {}

#Scope vertical calibration
set autoCalibrationProgress 0

#Trigger State
set triggerState 0

#Input voltage monitoring
set lastInputReading 0

#Errors already shown by scope::reportError (each different message is shown once)
set reportedErrors {}

#Pending re-request after unreadable bytes were thrown away (scope::recoverLostCapture)
set recoverId ""

#Pending request for the next capture (scope::processData); cancelled when the port closes
set acquireId ""

#For scope::watchdog: when bytes last arrived, the last capture was requested and processed (ms),
#and since when the "no reply" check applies
set lastData 0
set lastRequest 0
set lastCapture 0
set watchSince 0
#The same for strip chart / scan mode: when the last strip reply arrived, and since when the check applies
set lastStripReply 0
set stripWatchSince 0

#Capture requests ("c") sent but not answered yet.  Replies come back in request order, so while
#this is above 0 the reply being processed answers an older request (the network analyzer uses this
#to ignore captures it did not ask for).  Reset to 0 whenever a reply is considered lost.
set pendingCaptures 0

#Recovery from the CGM-101's stuck trigger (scope::unstickTrigger): 1 while waiting for the stale
#reply to the first recovery capture, the timer that gives up waiting for it, when recoveries were
#started (ms), and the rate code of the last capture request
set unstickPhase 0
set unstickId ""
set unstickTimes {}
set requestedRate ""

}

# scope::buildScope
#
# Creates the various widgets that make up the oscilloscope display and
# arranges them.
proc scope::buildScope {} {

	#Main frame to hold all oscilloscope widgets
	labelframe .scope	\
		-relief groove	\
		-borderwidth 2	\
		-text "Oscilloscope"	\
		-font {-weight bold -size -12}
	
	#Construct the vertical controls
	labelframe .scope.verticalA	\
		-relief groove	\
		-borderwidth 2	\
		-text "Channel A"	\
		-font {-weight bold -size -12}
	vertical::buildVertical .scope.verticalA A
	labelframe .scope.verticalB	\
		-relief groove	\
		-borderwidth 2	\
		-text "Channel B"	\
		-font {-weight bold -size -12}
	vertical::buildVertical .scope.verticalB B
	
	#Create the scope display
	frame .scope.display -relief raised -borderwidth 2
	display::setDisplayPath .scope.display
	display::buildDisplay
	display::buildGraph
	display::setMode normal
		
	#Construct the timebase controls
	labelframe .scope.timebase	\
		-relief groove	\
		-borderwidth 2	\
		-text "Timebase"	\
		-font {-weight bold -size -12}
	
	timebase::buildControls .scope.timebase
	
	#Construct the trigger controls
	labelframe .scope.trigger	\
		-relief groove	\
		-borderwidth 2	\
		-text "Trigger"	\
		-font {-weight bold -size -12}
	trigger::buildControls .scope.trigger
	
	#Place scope frames
	grid .scope.verticalA -row 1 -column 0
	grid .scope.verticalB -row 2 -column 0
	grid .scope.display -row 1 -column 1 -padx 5 -rowspan 2
	grid .scope.timebase -row 1 -column 2 -padx 5
	grid .scope.trigger -row 2 -column 2 -padx 5

	puts "DONE BUILDING THE SCOPE"
}

# scope::processData
#
# Accepts 1D array of data from the USB-serial port.  Converts data
# to 16-bit numbers and stores it in separate arrays for channel A and channel B
proc scope::processData {data} {
	variable scopeData
	variable triggerState
	
	set scope::lastCapture [clock milliseconds]
	if {$scope::pendingCaptures > 0} {incr scope::pendingCaptures -1}

	#Create arrays for each channel
	set dataA {}
	set dataB {}
	
	if {($::deviceType=="mini")||($::deviceType=="sig")} {
		#Pull the trigger state out of the data
		set triggerState [lindex $data 0]
		# IS adds: looks like if the triggering was done, the byte is 2, but if it was not then it is either 1 or 3 depending on the timescale (smaller ot larger than 1ms)
		set data [lrange $data 1 end]
	}

	#CGM-101 stuck trigger (scope::unstickTrigger): the stale reply to the first recovery capture is
	#thrown away, and a stale capture starts a recovery instead of being shown
	if {$::deviceType eq "mini"} {
		if {$scope::unstickPhase == 1} {
			scope::unstickStep2 1
			return
		}
		if {($triggerState == 1) && ($scope::requestedRate in {0 1 2 3 4 5})
				&& ($timebase::timebaseMode eq "normal") && [scope::unstickTrigger]} {
			return
		}
	}
	
	
	#Pointer/counter for traversing data array
	set j 0
	
	#Process samples for each channel
	for {set i 0} {$i < $scope::sampleDepth} {incr i} {
		
		#Get sample A
		set datum [lindex $data $j]
		set sample [expr {256*$datum}]
		incr j
		set datum [lindex $data $j]
		set sample [expr {$sample+$datum}]
		#Save the sample value
		lappend dataA $sample
		# puts "$j $sample"
		incr j
		
		#Get sample B
		set datum [lindex $data $j]
		set sample [expr {256*$datum}]
		incr j
		set datum [lindex $data $j]
		set sample [expr {$sample+$datum}]
		#Save the sample value
		lappend dataB $sample
		incr j
		
	}
	
	#A capture that arrives in scan / strip chart mode is ignored (below).  It must not replace the
	#last capture drawn either: the settings stamped on it would be the scan timebase's, and a resize
	#or Sin(x)/x toggle back in normal mode, before the next capture, redrew it 10 times stretched
	#(display::plotData's redraw).
	set ignored [expr {($::opMode == "CircuitGear") && ($timebase::timebaseMode ne "normal")}]

	if {!$ignored} {
		#Clear the existing scope data array and store the new values
		set scopeData [list $dataA $dataB]

		#Save values for export, together with how to convert them as of this capture: changing the
		#vertical scale, ground marker or Invert afterwards must not change the exported voltages
		set export::exportData [list $dataA $dataB	\
			[vertical::conversionSnapshot A] [vertical::conversionSnapshot B]	\
			[timebase::getSamplingRate]]
		#The same for the display: a redraw of this capture after a setting change (resize, Sin(x)/x
		#toggle) converts it as it was captured (display::captureVoltages)
		set display::captureSettings [list [lindex $export::exportData 2] [lindex $export::exportData 3]	\
			[timebase::getSamplingPeriod]]
	}


	if {$ignored} {
		#A capture that arrives in scan / strip chart mode (requested just before switching, or by a
		#trigger change) must not be drawn over the scan display or start a second, normal capture
		#loop next to the strip chart polling
		puts "Ignoring a capture that arrived in $timebase::timebaseMode mode"
	} elseif {$::opMode == "CircuitGear"} {
		#Draw the trace, trigger status, XY plot, spectrum, automatic measurements and math trace.
		#Each one is caught separately: an error in one of them must not stop the others or the
		#scope, because the next capture is only requested further down
		foreach step {display::plotData scope::updateTriggerStatus display::plotXY
				fft::updateFFT automeasure::automeasure math::updateMath distgui::capture} {
			if {[catch {$step} msg opts]} {
				scope::reportError $step $msg $opts
			}
		}
		
		#Get the next capture from the scope.  Cancel a request still scheduled, so two replies close
		#together can't leave two timers.  (Extra capture requests do not multiply on the CGM-101: a
		#new "c" replaces a capture in progress; tested: 3 extra requests, rate stayed 1 request/capture.)
		#At once, not after 10 ms: on Windows that waited for the next 15.6 ms timer tick, a third of
		#the time per capture at the fast timebases.  The window is redrawn while the reply comes.
		if {$trigger::triggerMode!="Single-Shot"} {
			after cancel $scope::acquireId
			set scope::acquireId [after 0 scope::acquireWaveform]
		}
		
		#See if we are calibrating scope offsets
		if {$scope::scopeOffsetCalibrationInProgress} {
			set scope::scopeOffsetData $scopeData
		}
	} elseif {$::opMode=="Signature"} {
		if {[catch {sig::plotData} msg opts]} {
			scope::reportError sig::plotData $msg $opts
		}
		
		set scope::acquireId [after 10 scope::acquireWaveform]
	} else {
		if {$scope::pendingCaptures > 0} {
			#A newer capture request is still outstanding, so this reply answers an earlier request
			#(e.g. one sent by a trigger or timebase change).  Taking it as the sweep's capture would
			#book every following point one frequency step too early.
			puts "NET:   ignoring an older capture, $scope::pendingCaptures request(s) still outstanding"
			if {$net::capturePending} {set net::ignoredCapture 1}
		} elseif {$net::analyzeEnable} {
			#An error while processing a sweep point stops the sweep cleanly, instead of leaving it
			#waiting for a capture that is never requested
			if {[catch {net::processFreqPoint} msg opts]} {
				set net::analyzeEnable 0
				after cancel $net::netTimeout
				scope::reportError net::processFreqPoint $msg $opts
			}
		} else {
			#A capture the stopped sweep had requested; nothing is waiting for it any more
			set net::capturePending 0
		}
	}
	
	
}

# scope::updateTriggerStatus
#
# Shows the trigger state of the latest capture in the status bar
proc scope::updateTriggerStatus {} {
	variable triggerState

	if {$trigger::triggerMode == "External"} {
		[display::getDisplayPath].statusBar configure -text "External Trigger"
	} else {
		#The Mini sends its trigger state with the scope data
		#The MK2 sends the trigger state automatically when a capture is started and
		#the status test is udpated in the usbSerial::processResponse procedure
		if {($::deviceType=="mini")||($::deviceType=="sig")} {
			if {$triggerState == 2} {
				[display::getDisplayPath].statusBar configure -text "Triggered"
			} else {
				[display::getDisplayPath].statusBar configure -text "Not Triggered"
			}
		} else {
			sendCommand f
		}
	}
}

# scope::reportError
#
# Errors while processing a capture are caught so the scope keeps running.  Every occurrence
# is printed to the console; each different error is shown once in the usual Tk error dialog.
proc scope::reportError {where msg opts} {
	variable reportedErrors
	puts "ERROR in $where: [dict get $opts -errorinfo]"
	if {[dict exists $reportedErrors $msg]} {return}
	dict set reportedErrors $msg 1
	#Raised again as a background error, so the event loop shows it and handles the dialog's
	#"Skip Messages" (calling the handler directly made that a second error)
	after idle [list return -options $opts $msg]
}

# scope::recoverLostCapture
#
# Called when unreadable bytes were thrown away: they were probably part of the reply the app
# was waiting for, which would then never arrive.  The rest of a garbled reply arrives as more
# unreadable chunks, so ask again only once, shortly after the last of them.
proc scope::recoverLostCapture {} {
	variable recoverId
	after cancel $recoverId
	set recoverId [after 100 scope::requestLostCapture]
}

proc scope::requestLostCapture {} {
	#The reply that was lost will never arrive
	set scope::pendingCaptures 0
	if {($timebase::timebaseMode eq "strip") || ($timebase::timebaseMode eq "scan")} {
		#Re-arms the single strip chart polling chain (it cancels any pending request first)
		scope::stripChartSample {}
	} elseif {($::opMode eq "CircuitGear") || ($::opMode eq "Signature")} {
		#In single-shot mode the user restarts the capture with the reset button
		if {$trigger::triggerMode ne "Single-Shot"} {
			scope::acquireWaveform
		}
	} elseif {$net::analyzeEnable && $net::capturePending} {
		#The sweep accepts whichever reply arrives first and ignores the other
		scope::acquireWaveform
	}
}

# scope::cancelCaptureRequests
#
# Cancels every scheduled capture request of the scope: the next capture (acquireId), a lost-reply
# request (recoverId) and the second step of a stuck-trigger recovery (unstickId).  Requests already
# sent are not affected.
proc scope::cancelCaptureRequests {} {
	after cancel $scope::acquireId
	after cancel $scope::recoverId
	after cancel $scope::unstickId
	set scope::unstickPhase 0
}

# scope::acquireWaveform
#
# Requests a new capture from the hardware.
proc scope::acquireWaveform {} {

	#Make sure the sampling settings are up-to-date
	timebase::updateTimebase
	
	#Get the input voltages
	#if {$::deviceType=="sig"} {
	#	set temp [clock clicks -milliseconds]
	#	if {[expr {$temp - $scope::lastInputReading}] > 1000} {
	#		sendCommand V
	#		set scope::lastInputReading $temp
	#	}
	#}
	
	#Request a new capture
	set scope::lastRequest [clock milliseconds]
	set scope::requestedRate [timebase::getPrescaler]
	incr scope::pendingCaptures
	sendCommand c
}

# scope::unstickTrigger
#
# The CGM-101 firmware (V1.2.1) can get its trigger stuck: a timer flag is left set, so every capture
# request is answered at once with the previous capture's samples and trigger byte 1, and the
# capture it then takes is never sent.  It happens after the Manual Trigger button (M), and after a
# rate change (B) that isn't followed by a capture within the auto-trigger time (for example when the
# GUI quits); it lasts until the device is unplugged.  At the fast rates (codes 0-5) byte 1 means
# exactly this: the other captures have 2 (triggered) or 3 (auto trigger).  See
# docs/CGM-101-firmware.md, "Known problems".
#
# Recovery, tested on the device: auto trigger off and the level out of reach, then a capture request.
# Its reply comes at once (stale, thrown away) and clears the flag.  A second request then waits
# for a trigger with the capture interrupt properly on; the user's level and auto trigger setting are
# sent again, and its reply is a good capture (2, or 3 from the auto trigger), processed as usual.
# Returns 1 when a recovery was started (the stale capture is not shown).
proc scope::unstickTrigger {} {
	variable unstickTimes
	set now [clock milliseconds]
	#At most 3 times in 10 s: if byte 1 keeps coming, something else is going on, and recovering
	#would only hold the scope up
	set recent {}
	foreach t $unstickTimes {if {$now - $t < 10000} {lappend recent $t}}
	if {[llength $recent] >= 3} {
		set unstickTimes $recent
		puts "SCOPE: trigger byte 1 at a fast rate again; not recovering (3 times in 10 s already)"
		return 0
	}
	lappend recent $now
	set unstickTimes $recent
	puts "SCOPE: capture with trigger byte 1 at a fast rate: the device's trigger is stuck, recovering"

	set scope::unstickPhase 1
	sendCommand r
	sendCommand "T 4095"
	set scope::lastRequest $now
	incr scope::pendingCaptures
	sendCommand c
	#If the device wasn't stuck after all, this request waits for a trigger that can't come: carry on
	#without its reply after a while (the next request replaces it)
	after cancel $scope::unstickId
	set scope::unstickId [after 500 {scope::unstickStep2 0}]
	return 1
}

# scope::unstickStep2
#
# Second step of scope::unstickTrigger, when the first recovery capture has answered (answered 1) or
# hasn't within 500 ms (answered 0)
proc scope::unstickStep2 {answered} {
	after cancel $scope::unstickId
	if {$scope::unstickPhase != 1} {return}
	set scope::unstickPhase 0
	#Not in strip chart / scan mode: a 'c' would stop the device's strip sampler
	if {$timebase::timebaseMode ne "normal"} {return}
	#The capture that replaces the stale one: in the oscilloscope, and for a network analyzer sweep
	#waiting for its point.  The stale capture was the sweep's own request (thrown away by
	#processData), so without this one nothing asks again and the sweep stopped after its 12 s
	#timeout with "Input signal was not detected".  On the original firmware that is the usual
	#case: entering the analyzer sends M, which leaves the trigger stuck.  This reply reaches
	#net::processFreqPoint as the point's capture (no older request outstanding).
	set sweepWaits [expr {($::opMode in {Netalyzer Impedance}) && $net::analyzeEnable && $net::capturePending}]
	if {($::opMode eq "CircuitGear") || $sweepWaits} {
		#A request that was never answered is replaced by this one: it gets only one reply
		if {$answered} {incr scope::pendingCaptures}
		set scope::lastRequest [clock milliseconds]
		sendCommand c
	}
	#The trigger level and auto trigger setting back, in any mode (trigger::selectTriggerMode).
	#In a sweep these are the analyzer's own: Auto and 0 V (net::analyze, net::analyzeFrequency).
	trigger::updateTriggerLevel
	sendCommand [expr {($trigger::triggerMode eq "Auto") ? "R" : "r"}]
}

# scope::watchdog
#
# The next capture is only requested when a reply has been processed, so a lost reply would stop
# the scope for good.  Checks every 500 ms for the two ways that happens.
proc scope::watchdog {} {
	variable watchSince
	variable stripWatchSince
	after 500 scope::watchdog
	set now [clock milliseconds]
	#Disconnected, or the device is still being set up after connecting (initializeCGR, see
	#usbSerial::openSerialPort): no checks, and the "no reply" timers start again from now
	if {($usbSerial::serialStatus ne "Connected") || ([info exists ::cgrInitializing] && $::cgrInitializing)} {
		set watchSince $now
		set stripWatchSince $now
		return
	}

	#A: something has sat in the receive buffer for a second with no new bytes.  Process it once
	#more (it may be a complete message that arrived behind another one); if that changes nothing
	#it is the start of a reply whose rest was lost: throw it away and ask again
	if {[llength $usbSerial::receivedData] && ($now - $scope::lastData > 1000)} {
		set before [llength $usbSerial::receivedData]
		catch {usbSerial::processResponse}
		if {[llength $usbSerial::receivedData] == $before} {
			puts "WATCHDOG: discarding $before bytes of an incomplete reply"
			set usbSerial::receivedData {}
			scope::recoverLostCapture
		}
		set scope::lastData $now
		return
	}

	#C: strip chart / scan mode polls for a sample every 50 ms and the device answers every poll
	#("S" + sample, or "s" when it has none yet).  No answer for 2 s means a poll or its reply
	#was lost: re-arm the polling chain (scope::requestLostCapture does that in these modes)
	set stripMode [expr {$timebase::timebaseMode in {strip scan}}]
	if {!$stripMode || !$scope::stripChartEnabled || ($::opMode ne "CircuitGear")} {
		set stripWatchSince $now
	} elseif {$now - max($scope::lastStripReply, $stripWatchSince) > 2000} {
		puts "WATCHDOG: no strip chart reply, polling again"
		set stripWatchSince $now
		scope::requestLostCapture
	}

	#B: with auto trigger the device always answers, so no capture long after the request means it
	#was lost.  Only in scope mode with auto trigger: Normal/External wait for a trigger for as long as
	#it takes, Single-Shot waits for the user, and the network analyzer has its own timeout
	if {($::opMode ne "CircuitGear") || ($timebase::timebaseMode ne "normal") || ($trigger::triggerMode ne "Auto")} {
		set watchSince $now
		return
	}
	set waitingSince [expr {max($scope::lastRequest, $watchSince)}]
	#Capture time + auto trigger delay (at most 2 s on the Mini) + 2 s margin
	set limit [expr {1000.0*$scope::sampleDepth*[timebase::getSamplingPeriod] + 4000}]
	if {($scope::lastRequest > $scope::lastCapture) && ($now - $waitingSince > $limit)} {
		puts "WATCHDOG: no reply to the capture request, asking again"
		set scope::pendingCaptures 0
		scope::acquireWaveform
	}
}

# scope::startStripChart
#
# This process switches the hardware from sampling mode to strip chart/scan mode.
proc scope::startStripChart {} {
	variable stripDataFile
	variable nextWriteToDisk
	variable writeToDiskThreshold
	variable samplesOnDisk

	#No more normal capture requests: a 'c' (the next capture, a lost-reply request or a stuck-
	#trigger recovery still scheduled) would stop the strip sampler
	scope::cancelCaptureRequests

	#Figure out if we are in scan mode or strip chart mode
	if {$timebase::stripChartMode == "scan"} {
		#Scan mode - send the correct prescaler setting to the hardware for this timebase
		timebase::updateStripSamplePeriod [timebase::getPrescaler]
		#Update the status bar text
		[display::getDisplayPath].statusBar configure -text "Scan Mode"
	} else {
		#Strip chart mode (the Start button): a new recording.  When it streams to disk, ask
		#before overwriting the file, before anything is cleared (the recording in memory used
		#to be cleared first, so answering No still lost it).
		if {$recorder::streamEnable && [file exists $scope::stripDataFile]} {
			set answer [tk_messageBox	\
				-default no	\
				-icon warning	\
				-message "Warning: Strip chart data file exists.\nOverwrite it?"	\
				-parent .	\
				-title "File Exists..."	\
				-type yesno]
			if {$answer!="yes"} {return}
		}
		#Start pressed during a recording: stop it and start a new one.  (It used to carry on
		#numbering from 0 into the same stream file, after dropping the samples not yet written.)
		if {$scope::stripChartEnabled} {
			set scope::stripChartEnabled 0
			after cancel $scope::stripPollId
			sendCommand "X"
		}
		#Strip chart mode - update the hardware with the correct sampling interval
		if {($::deviceType=="mini")||($::deviceType=="sig")} {
			switch $timebase::stripChartSamplePeriod {
				"20" {timebase::updateStripSamplePeriod "D"}
				"50" {timebase::updateStripSamplePeriod "E"}
				"100" {timebase::updateStripSamplePeriod "F"}
				"200" {timebase::updateStripSamplePeriod "G"}
				"500" {timebase::updateStripSamplePeriod "H"}
				"1000" {timebase::updateStripSamplePeriod "I"}
				"2000" {timebase::updateStripSamplePeriod "J"}
			}
		} else {
			switch $timebase::stripChartSamplePeriod {
				"20" {timebase::updateStripSamplePeriod "G"}
				"50" {timebase::updateStripSamplePeriod "H"}
				"100" {timebase::updateStripSamplePeriod "I"}
				"200" {timebase::updateStripSamplePeriod "J"}
				"500" {timebase::updateStripSamplePeriod "K"}
				"1000" {timebase::updateStripSamplePeriod "L"}
				"2000" {timebase::updateStripSamplePeriod "M"}
			}
		}
		#Update the status bar text
		[display::getDisplayPath].statusBar configure -text "Strip Chart Mode"
	}
	
	#Reset all counters and data structures
	scope::resetStripChart
	
	#Scan mode already sampling (restarted after a setting change): the sampler keeps running
	if {$scope::stripChartEnabled} {
		return
	}

	#Only a strip chart recording is streamed to disk (scan mode used to ask to overwrite, and
	#empty, the recorded file; answering No left scan mode without sampling)
	if {$recorder::streamEnable && ($timebase::stripChartMode eq "strip")} {
		#Open the file and close it to erase contents (it may be open in another program)
		if {[catch {close [open $stripDataFile w]} msg]} {
			tk_messageBox	\
				-icon warning	\
				-message "The stream file could not be written:\n$msg\nThe recording was not started."	\
				-parent .	\
				-title "Strip Chart"	\
				-type ok
			#Let the user pick another file
			.recorder.recording.streamEnable configure -state normal
			.recorder.recording.selectFile configure -state normal
			return
		}
		#Set up for the next write to the file
		set nextWriteToDisk [expr {$writeToDiskThreshold+1}]
		set samplesOnDisk 0
	}
	
	#If we are in strip chart mode, disable the stream controls so they cannot
	#be changed unless the recording is stopped and restarted
	if {$timebase::timebaseMode == "strip"} {
		.recorder.recording.streamEnable configure -state disabled
		.recorder.recording.selectFile configure -state disabled
	}
	
	#Start the strip chart sampler
	sendCommand "C"
	
	#Get a sample
	set scope::stripChartEnabled 1
	sendCommand "F"
}

# scope::resetStripChartMenu
#
# Options > Reset Strip Chart.  While a recording streams to disk, a reset starts a new
# recording with a new file (asks before overwriting); clearing only the memory left the file
# continuing with sample numbers from 0 after a gap.
proc scope::resetStripChartMenu {} {
	if {($timebase::stripChartMode eq "strip") && $scope::stripChartEnabled && $recorder::streamEnable} {
		scope::startStripChart
		return
	}
	scope::resetStripChart
}

# scope::resetStripChart
#
# This process clears all data structures used by the strip chart in preparation
# for a new capture.
proc scope::resetStripChart {} {
	variable stripData
	variable stripSample
	variable stripStart
	
	#Clear data strcutres
	set stripData {}
	set stripSample 0
	set scope::samplesOnDisk 0
	set scope::nextWriteToDisk $scope::writeToDiskThreshold

	#Reset the plot position on the graph display
	set display::xStart 0
	set display::xEnd 10
	set display::xSpan 10
	
	#Get the current time
	set temp [clock milliseconds]
	set now [clock format $temp -format "%D %T"]
	set stripStart $now

	#Reset the data array in the data recorder window
	if {$timebase::stripChartMode=="strip"} {
		array unset recorder::dataTable
	}

	#Clear the plot display and reset the x-axis
	display::clearDisplay
	display::xAxisLabels

}

# scope::stopStripChart
#
# Stops the current strip chart sampling
proc scope::stopStripChart {} {

	#Stop the strip chart sampler
	set scope::stripChartEnabled 0
	after cancel $scope::stripPollId
	sendCommand "X"

	#Write the samples that have not reached the disk yet
	if {$recorder::streamEnable && ($timebase::stripChartMode=="strip")} {
		scope::flushStripData
	}

	#Re-enable the stream controls
	if {$timebase::timebaseMode == "strip"} {
		.recorder.recording.streamEnable configure -state normal
		.recorder.recording.selectFile configure -state normal
	}

}

# scope::stripChartConnectionLost
#
# Called when the port closes: the strip chart / scan sampling ends with the connection.  Like
# scope::stopStripChart, but nothing is sent (there is no device).  Without this the GUI still
# thought sampling was running after a reconnect, so scan mode was never restarted.
proc scope::stripChartConnectionLost {} {
	if {!$scope::stripChartEnabled} {return}
	set scope::stripChartEnabled 0
	after cancel $scope::stripPollId
	#Keep the samples recorded so far
	if {$recorder::streamEnable && ($timebase::stripChartMode=="strip")} {
		catch {scope::flushStripData}
	}
	if {$timebase::timebaseMode == "strip"} {
		catch {.recorder.recording.streamEnable configure -state normal}
		catch {.recorder.recording.selectFile configure -state normal}
	}
}

# scope::stripChartSample
#
# Processes 1D strip chart data received from the USB-serial port.
proc scope::stripChartSample {data} {
	variable stripData
	variable stripSample
	variable nextWriteToDisk
	variable samplesOnDisk
	variable writeToDiskThreshold
	variable stripDataFile

	#For scope::watchdog: the device answered a poll
	set scope::lastStripReply [clock milliseconds]

	if {[llength $data]} {
		#Process the raw data from the hardware
		set dataA [expr {[lindex $data 0]*256+[lindex $data 1]}]
		set dataB [expr {[lindex $data 2]*256+[lindex $data 3]}]
		#Each sample: {number time screenA screenB inputA inputB}.  The screen voltages (input plus the
		#ground marker) position the trace; the recorder table and the files get the input voltages,
		#which used to include the ground marker offset.
		set inA [vertical::convertSampleVoltage $dataA A]
		set inB [vertical::convertSampleVoltage $dataB B]
		set scrA [expr {$cursor::chAGndVoltage + $inA}]
		set scrB [expr {$cursor::chBGndVoltage + $inB}]

		#If we're in scan mode, reset the plot data once it reaches the right-hand side of the screen
		if {$timebase::stripChartMode=="scan"} {
		
			#Calculate the current x-position of the sample on the screen
			set xT [expr {[timebase::getSamplingPeriod]*$stripSample}]
		
			#Reset the current x-position if we have reached the right side of the screen
			if {$xT > [expr {$timebase::timebaseSetting*10.0}]} {
				scope::resetStripChart
				set xT 0
			}
			
			#Save the current sample to the strip chart display data array
			lappend stripData [list $stripSample $xT $scrA $scrB $inA $inB]
			incr stripSample
		} else {
			#Strip chart mode - calculate the x-position of this sample
			set xT [expr {[timebase::stripSamplePeriodSeconds]*$stripSample}]
		
			#Save the current samples to the strip chart display data array
			lappend stripData [list $stripSample $xT $scrA $scrB $inA $inB]
			incr stripSample
			
			#Check to see if we need to update the table
			if {$recorder::autoScroll} {
				set recorder::tableEndIndex $stripSample
				if {$recorder::tableEndIndex<10} {
					set recorder::tableEndIndex 10
				}
				set recorder::tableStartIndex [expr {$stripSample-9}]
				if {$recorder::tableStartIndex<0} {
					set recorder::tableStartIndex 0
				}
				recorder::updateDataTable
			}
			#See if we need to write this data to disk
			if {$recorder::streamEnable && ($stripSample>=$nextWriteToDisk)} {
				if {$::debugLevel>2} {
					puts "Strip chart write to disk"
				}
				scope::flushStripData
			}
		}
			
		#Plot the data on the screen
		if {$timebase::stripChartMode=="scan"} {
			display::plotScan
		} else {
			display::plotStrip
		}
	}
	
	#Get the next sample.  Keep a single polling chain: cancel any pending request
	#and only re-arm while sampling is running, otherwise each stop/start adds a chain
	after cancel $scope::stripPollId
	if {$scope::stripChartEnabled && (($timebase::timebaseMode=="strip")||($timebase::timebaseMode=="scan"))} {
		#One request returns every sample waiting in the device's buffer, so polling every 50 ms
		#loses nothing even at a 20 ms sample period (tested on a CGM-101: 252 of 251 samples in 5 s)
		set scope::stripPollId [after 50 {sendCommand "F"}]
	}
}

# scope::flushStripData
#
# Appends the strip chart samples not yet on disk to the stream file
proc scope::flushStripData {} {
	variable stripData
	variable stripSample
	variable samplesOnDisk
	variable nextWriteToDisk
	variable writeToDiskThreshold
	variable stripDataFile

	if {$samplesOnDisk >= $stripSample} {return}
	if {[catch {open $stripDataFile a} fileHandle]} {
		puts "Unable to write strip chart data: $fileHandle"
		return
	}
	#File lines stay "number time A B", with the input voltages
	foreach sample [lrange $stripData $samplesOnDisk end] {
		puts $fileHandle [scope::stripRecord $sample]
	}
	close $fileHandle
	set samplesOnDisk $stripSample
	set nextWriteToDisk [expr {$stripSample+$writeToDiskThreshold}]
}

# scope::getStripSample
#
# Extracts a sample (sampleNum) from the strip chart data array
proc scope::getStripSample {sampleNum} {
	variable stripData
	variable stripDataFile

	return [lindex $stripData $sampleNum]

}

# scope::stripRecord
#
# A strip chart sample as recorded (table and files): {number time inputA inputB}, the voltages
# at the inputs without the ground marker offset
proc scope::stripRecord {datum} {
	return [list [lindex $datum 0] [lindex $datum 1] [lindex $datum 4] [lindex $datum 5]]
}