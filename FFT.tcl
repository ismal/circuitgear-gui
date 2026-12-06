#File: FFT.tcl
#Syscomp Electronic Design
#Spectrum Analysis Toolbox

#JG
#Copyright 2008 Syscomp Electronic Design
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

#The fourier math package is the basis for spectrum analysis
package require math::fourier 1.0.1

#Add a menubar item to the main window to access the FFT
.menubar.tools.toolsMenu add command	\
	-label "Spectrum Analysis"	\
	-command fft::createFFT
.menubar.tools.toolsMenu add separator

namespace eval fft {

#FFT Display Geometry
set fftCanvasSize 500
set fftXBorder 40
set fftXLength [expr {$fftCanvasSize-2*$fftXBorder}]
set fftYBorder 20
set fftYLength [expr {$fftCanvasSize-2*$fftYBorder }]
set linearMax 5

#FFT Interface Control Variables
set fftScale linear
set fftWindow rectangular
set fftSource A
set fftEnable 0

set thd "n/a"

set thdArray {}
#Spectrum bin the THD average belongs to; moving the cursor starts a new average
set thdIndex -1

#High-resolution THD (fft::updateHighRes): each harmonic is measured with its phase relative to the
#fundamental and averaged over many captures, so noise averages out and real harmonics remain
variable hrEnable 0
variable hrCount 64
#Subtract the harmonics already present on the other channel (the circuit's input)
variable hrReference 0
#Whether the circuit inverts: auto (detected from the fundamentals' phases), normal or inverting
variable hrPolarity auto
variable hrMaxHarmonic 10
variable hrText "Off"
#Sums of the block being averaged, and the results of the last completed block
variable hrAcc {}
variable hrDoneText ""
#Blackman-Harris window weights by record length
variable hrWindows {}

}

#Create Spectrum Analysis Window
#----------------
#This procedure creates the spectrum analysis window, initializes all widgets,
#and performs the geometry placement.  It also sets the fftEnable global variable
#which signals that the FFT analysis is running.
proc fft::createFFT {} {
	variable fftEnable
	variable fftCanvasSize
	variable fftXBorder
	variable fftXLength
	variable fftYBorder
	variable fftYLength
	variable freqPos

	#Check to see if the FFT windows is already running, if so, raise it
	if {[winfo exists .fft]} {
		wm deiconify .fft
		raise .fft
		return
	}

	#Create the FFT Window
	toplevel .fft
	wm resizable .fft 0 0
	wm title .fft "Frequency Spectrum"
	
	label .fft.title	\
	-text "Frequency Spectrum Analysis"	\
	-font {-weight bold -size 14}
	
	#Vertical Scale Controls
	frame .fft.scale	\
		-relief groove	\
		-borderwidth 2

	label .fft.scale.title	\
		-text "Vertical Scale"	\
		-font {-weight bold -size 10}

	radiobutton .fft.scale.linear	\
		-text "Linear"	\
		-value "linear"	\
		-variable fft::fftScale
		
	button .fft.scale.linearMax	\
		-text "Set Max Scale"	\
		-command fft::setMaxScale

	radiobutton .fft.scale.log	\
		-text "Logarithmic"	\
		-value "log"			\
		-variable fft::fftScale
		
	grid .fft.scale.title -row 0 -column 0 -sticky we
	grid .fft.scale.linear -row 1 -column 0 -sticky w
	grid .fft.scale.linearMax -row 2 -column 0 -sticky w
	grid .fft.scale.log -row 3 -column 0 -sticky w

	#FFT Windowing Controls
	frame .fft.window	\
		-relief groove	\
		-borderwidth 2
		
	label .fft.window.title	\
		-text "FFT Window"	\
		-font {-weight bold -size 10}

	radiobutton .fft.window.rectangular	\
		-text "Rectangular"	\
		-value rectangular	\
		-variable fft::fftWindow
		
	radiobutton .fft.window.hamming	\
		-text "Hamming"	\
		-value hamming	\
		-variable fft::fftWindow
		
	radiobutton .fft.window.hann	\
		-text "Hann"	\
		-value hann	\
		-variable fft::fftWindow
		
	radiobutton .fft.window.triangular	\
		-text "Triangular"	\
		-value triangular	\
		-variable fft::fftWindow

	# IS addition, option for the flat-top windowing
	radiobutton .fft.window.flattop	\
		-text "Flat Top"	\
		-value flattop	\
		-variable fft::fftWindow
		
	grid .fft.window.title -row 0 -column 0 -columnspan 2 -sticky we
	grid .fft.window.rectangular -row 1 -column 0 -sticky w
	grid .fft.window.hamming -row 2 -column 0 -sticky w
	grid .fft.window.hann -row 3 -column 0 -sticky w
	grid .fft.window.triangular -row 4 -column 0 -sticky w
	grid .fft.window.flattop -row 5 -column 0 -sticky w


	#FFT Data Source Controls
	frame .fft.source	\
		-relief groove	\
		-borderwidth 2
		
	label .fft.source.title	\
		-text "FFT Source"	\
		-font {-weight bold -size 10}
		
	radiobutton .fft.source.a	\
		-text "Channel A"		\
		-value A			\
		-variable fft::fftSource
		
	radiobutton .fft.source.b	\
		-text "Channel B"		\
		-value B			\
		-variable fft::fftSource
		
	grid .fft.source.title -row 0 -column 0 -sticky we
	grid .fft.source.a -row 1 -column 0 -sticky we
	grid .fft.source.b -row 2 -column 0 -sticky we
	
	#Sampling Information
	frame .fft.sample	\
		-relief groove	\
		-borderwidth 2
		
	label .fft.sample.rateLabel	\
		-text "Sampling Rate"
		
	label .fft.sample.rate	\
		-relief sunken	\
		-textvariable fft::fftSampleRate	\
		-width 15
		
	label .fft.sample.numLabel	\
		-text "Number of Samples"
	
	label .fft.sample.numSamples	\
		-relief sunken	\
		-textvariable fft::fftSamples	\
		-width 15

	#IS addition, fieldto show the value of THD
	label .fft.sample.thdLabel	\
		-text "THD %"
	
	label .fft.sample.thdValue	\
		-relief sunken	\
		-textvariable fft::thd	\
		-width 15
		
	grid .fft.sample.rateLabel -row 0 -column 0
	grid .fft.sample.rate -row 1 -column 0
	grid .fft.sample.numLabel -row 2 -column 0
	grid .fft.sample.numSamples -row 3 -column 0
	grid .fft.sample.thdLabel -row 4 -column 0
	grid .fft.sample.thdValue -row 5 -column 0
	
	#Button to break out the controls

	
	#FFT Display
	canvas .fft.display	\
	-width $fftCanvasSize		\
	-height $fftCanvasSize	\
	-background "dark slate gray"

	#Draw the Axes
	.fft.display create line	\
		$fftXBorder $fftYBorder $fftXBorder [expr {$fftYBorder + $fftYLength}]	\
		-fill white
	.fft.display create line	\
		$fftXBorder [expr {$fftYBorder+$fftYLength}] [expr {$fftXBorder+$fftXLength}] [expr {$fftYBorder+$fftYLength}]	\
		-fill white
		
	#Draw the frequency cursor
	.fft.display create line	\
		[expr {$fftXBorder+$fftXLength/2}] $fftYBorder	\
		[expr {$fftXBorder+$fftXLength/2}] [expr {$fftYBorder+$fftYLength}]	\
		-fill green	\
		-tag freqCursor
	.fft.display create polygon	\
		[expr {$fftXBorder+$fftXLength/2-5}] $fftYBorder	\
		[expr {$fftXBorder+$fftXLength/2+5}] $fftYBorder	\
		[expr {$fftXBorder+$fftXLength/2}] [expr {$fftYBorder+7}]	\
		[expr {$fftXBorder+$fftXLength/2-3}] $fftYBorder	\
		-fill green	\
		-tag freqCursor
	
	#Initialize Frequency Cursor Position
	set freqPos [expr {$fftXBorder+$fftXLength/2}]
	.fft.display bind freqCursor <Button-1> {fft::markFreqStart freqCursor %x}
	.fft.display bind freqCursor <B1-Motion> {fft::moveFreqCursor %x}
	
	#Left and right arrows move cursor by one pixel
	bind .fft <KeyPress-Left> {set fft::freqStart $fft::freqPos; fft::moveFreqCursor [expr {$fft::freqPos-1}]}
	bind .fft <KeyPress-Right> {set fft::freqStart $fft::freqPos; fft::moveFreqCursor [expr {$fft::freqPos+1}]}
		
	#High-resolution THD: harmonics averaged over many captures (fft::updateHighRes)
	frame .fft.hr	\
		-relief groove	\
		-borderwidth 2

	label .fft.hr.title	\
		-text "High-Resolution THD"	\
		-font {-weight bold -size 10}

	checkbutton .fft.hr.enable	\
		-text "Enable (uses the FFT source channel)"	\
		-variable fft::hrEnable	\
		-command fft::resetHighRes

	label .fft.hr.countLabel	\
		-text "Captures to average:"

	frame .fft.hr.count
	foreach count {16 32 64 256} {
		radiobutton .fft.hr.count.c$count	\
			-text $count	\
			-value $count	\
			-variable fft::hrCount	\
			-command fft::resetHighRes
		pack .fft.hr.count.c$count -side left
	}

	checkbutton .fft.hr.reference	\
		-text "Subtract reference (other channel)"	\
		-variable fft::hrReference	\
		-command fft::resetHighRes

	label .fft.hr.polarityLabel	\
		-text "Circuit:"

	frame .fft.hr.polarity
	foreach {value text} {auto "Auto" normal "Not inverting" inverting "Inverting"} {
		radiobutton .fft.hr.polarity.$value	\
			-text $text	\
			-value $value	\
			-variable fft::hrPolarity	\
			-command fft::resetHighRes
		pack .fft.hr.polarity.$value -side left
	}

	label .fft.hr.note	\
		-text "Reference: the other channel on the circuit's\ninput. Assumes the circuit's gain is flat up\nto the 10th harmonic. Auto takes a phase shift\nof more than 90 degrees as inverting."	\
		-justify left

	button .fft.hr.restart	\
		-text "Restart"	\
		-command fft::resetHighRes

	label .fft.hr.result	\
		-textvariable fft::hrText	\
		-font TkFixedFont	\
		-justify left	\
		-anchor nw	\
		-width 38	\
		-height 19	\
		-relief sunken

	grid .fft.hr.title -row 0 -column 0 -columnspan 2 -sticky we
	grid .fft.hr.enable -row 1 -column 0 -columnspan 2 -sticky w
	grid .fft.hr.countLabel -row 2 -column 0 -sticky w
	grid .fft.hr.count -row 2 -column 1 -sticky w
	grid .fft.hr.reference -row 3 -column 0 -columnspan 2 -sticky w
	grid .fft.hr.polarityLabel -row 4 -column 0 -sticky w -padx {20 0}
	grid .fft.hr.polarity -row 4 -column 1 -sticky w
	grid .fft.hr.note -row 5 -column 0 -columnspan 2 -sticky w -padx 4
	grid .fft.hr.result -row 6 -column 0 -columnspan 2 -padx 4 -pady 4
	grid .fft.hr.restart -row 7 -column 0 -columnspan 2 -pady {0 4}
	fft::resetHighRes

	#Arrange the FFT user interface
	grid .fft.title -row 0 -column 0 -columnspan 2 -sticky w
	grid .fft.display -row 1 -column 1 -rowspan 4
	grid .fft.scale -row 1 -column 0 -sticky we
	grid .fft.source -row 2 -column 0 -sticky we
	grid .fft.window -row 3 -column 0 -sticky we
	grid .fft.sample -row 4 -column 0 -sticky we -padx 4
	grid .fft.hr -row 1 -column 2 -rowspan 4 -sticky n -padx 4

	bind .fft <Destroy> {set fft::fftEnable 0}
	set fftEnable 1

	# IS addition, buffer with up to 10 values for computing THD in % as a running average.
	# It starts empty (it used to start with ten 100 % values, and grew by ten more each time
	# the window was opened, so the readout averaged old values).
	set fft::thdArray {}
	set fft::thdIndex -1
	set fft::thd "n/a"
}

#Update Spectrum Display
#----------------
#This procedure is called each time there is new data available from the scope.  This
#is where we perform the actual FFT number crunching and plot the spectrum on the
#display.
proc fft::updateFFT {} {
	variable fftYLength
	variable fftXLength
	variable fftXBorder
	variable fftYBorder
	variable fftCanvasSize
	variable fftScale
	variable fftSource
	variable fftSamples
	variable fftSampleRate
	variable fft
	
	if {!$fft::fftEnable} {return}
	
	#Determine which channel data we will be processing
	if {$fftSource == "A" } {
		#set fftData [lindex $export::exportData 0]
		set fftData [lindex $scope::scopeData 0]
		set stepSize [vertical::getStepSize A]
	} else {
		#set fftData [lindex $export::exportData 1]
		set fftData [lindex $scope::scopeData 1]
		set stepSize [vertical::getStepSize B]
	}
	
	if {[llength $fftData] > 1024} {
		set fftData [lrange $fftData 0 1023]
	}
	
	#Convert the data into voltage values
	set norm [vertical::sampleVoltages $fftData $fftSource]
	
	#Determine the number of samples
	set normLength [llength $norm]
	
	#Window weights.  The spectrum is divided by their sum below, so every window shows the true
	#amplitude of a sine on a bin (coherent gain), as the rectangular window always did.
	#The flat top window (IS addition) is the best choice for accurate amplitudes when the
	#harmonics are clearly separable.
	set weights {}
	for {set n 0} {$n < $normLength} {incr n} {
		switch $fft::fftWindow {
			"hamming"    {lappend weights [expr {0.53836-0.46164*cos(2*$::pi*$n/($normLength-1))}]}
			"hann"       {lappend weights [expr {0.5*(1-cos(2*$::pi*$n/($normLength-1)))}]}
			"triangular" {lappend weights [expr {(2.0/($normLength-1))*(($normLength-1)/2.0-abs($n-($normLength-1)/2.0))}]}
			"flattop"    {lappend weights [expr {1.0 - 1.93*cos(2*$::pi*$n/($normLength-1)) + 1.29*cos(4*$::pi*$n/($normLength-1))
			                                     - 0.388*cos(6*$::pi*$n/($normLength-1)) + 0.028*cos(8*$::pi*$n/($normLength-1))}]}
			default      {lappend weights 1.0}
		}
	}
	set norm [lmap datum $norm w $weights {expr {$w*$datum}}]
	set windowSum [tcl::mathop::+ {*}$weights]
	
	#Determine the length of the FFT to the next higher power of 2
	set powTwo [expr {log10($normLength)/log10(2)}]
	set powTwo [expr {ceil($powTwo)}]
	set fftLength [expr {pow(2,$powTwo)}]
	set fftSamples $fftLength
	
	#Pad the data with zeros to ensure that we have a record length
	#that is a power of 2
	while {[llength $norm] < $fftLength} {lappend norm 0}
	
	#Calculate the effective sampling rate by dividing the hardware sampling rate
	#by the burstIncrement.  The burstIncrement is used to subsample the data.
	#set fftSampleRate [lindex $export::exportData 4]
	set fftSampleRate [timebase::getSamplingRate]
	
	#Format the effective sampling rate for display purposes
	if {$fftSampleRate >=1E6} {
		set fftSampleRate [expr {$fftSampleRate/1.0E6}]
		set fftSampleRate [format "%.1f" $fftSampleRate]
		set fftSampleRate "$fftSampleRate MS/s"
	} elseif {$fftSampleRate >=1E3} {
		set fftSampleRate [expr {$fftSampleRate/1.0E3}]
		set fftSampleRate [format "%.1f" $fftSampleRate]
		set fftSampleRate "$fftSampleRate kS/s"
	} else {
		set fftSampleRate [format "%.1f" $fftSampleRate]
		set fftSampleRate "$fftSampleRate S/s"
	}
	
	#Crunch the numbers: FFT analysis
	set fft [::math::fourier::dft $norm]
	
	#Extract the spectrum data from the FFT data
	set spectrum {}
	set halfLength [expr {([llength $fft]/2)+1}]
	for {set index 0} {$index < $halfLength} {incr index} {
		#Read the complex number list from the FFT data
		set complex [lindex $fft $index]
		#Seperate the complex number into the real and complex parts
		set r [lindex $complex 0]
		set i [lindex $complex 1]
		#Compute the power sprectrum
		set temp [expr {sqrt(($r*$r)+($i*$i))}]
		#Except for the DC value, we double the result
		if { $index > 0} {
			set temp [expr {$temp*2.0}]
		}
		lappend spectrum $temp
	}
	
	#Linear Scaling
	set spectrumLinear {}
	foreach element $spectrum {
		lappend spectrumLinear [expr {$element/$windowSum}]
	}

	#Logarithmic Scaling
	set spectrumLog {}
	if {$fftScale == "log"} {
		#The A/D Step Size is used as the 0dB reference
		set ref $stepSize
		#Compute the logarithmically scaled spectrum
		foreach element $spectrumLinear {
			if {$element < $stepSize} {
				#Make sure that we don't take the log of zero and discard
				#numbers from the FFT analysis that are smaller than the A/D
				#step size.
				set element $stepSize
			} 
			#Compute the power spectrum
			lappend spectrumLog [expr {20.0*log10($element/$ref)}]
		}
	}
	
	#Scale the data for the screen and create an array for plotting
	set plotData {}
	if {$fftScale == "linear"} {
		#set linMax [expr {ceil(512.0*$stepSize)}]
		set linMax $fft::linearMax
		foreach datum $spectrumLinear {
			lappend plotData [expr {$fftYBorder+$fftYLength-($datum/$linMax*$fftYLength)}]
		}
	} else {
		#The maximum dynamic range is 60 dB (20*log(1024)), so the log scale span is 60 dB
		foreach datum $spectrumLog {
			lappend plotData [expr {$fftYBorder+$fftYLength-$fftYLength*($datum/60.0)}]
		}
	}
	
	#Scale the spectrum to take up the full X-Axis, the x-axis labelling is taken
	#care of by the cursor routines.
	set xLength [llength $plotData]
	set xLength [expr {$xLength*1.0}]
	set drawSpectrum {}
	for {set index 0} {$index < $xLength} {incr index} {
		#Calculate the relative position of this sample on the x-axis
		set x [expr {(($index+1)/$xLength*$fftXLength)+$fftXBorder}]
		#Pull the corresponding power spectrum value from the list
		set point [lindex $plotData $index]
		#Save this x,y pair for plotting
		lappend drawSpectrum $x $point
	}
	
	#Spectrum colors should match the coloring of the traces in the main window.
	if {$fftSource == "A"} {
		set spectrumColor yellow
	} else {
		set spectrumColor cyan
	}
	
	#Plot the FFT data on the spectrum display
	.fft.display delete fftPlot
	.fft.display create line	\
		$drawSpectrum	\
		-fill $spectrumColor	\
		-tag fftPlot
		
	#Show the reference for the logarithmic scale
	if {$fftScale == "log"} {
		.fft.display delete fftRef
		set refText "0dB = $ref V"
		.fft.display create text	\
			[expr {$fftXBorder+$fftXLength/2.0}] [expr {$fftYBorder/2.0}]	\
			-fill white	\
			-tag fftRef	\
			-text $refText
	} else {
		#Linear display, remove the log reference
		.fft.display delete fftRef
	}
	
	#Update the Y-Axis
	if {$fftScale == "linear"} {
		fftLinearScale
	} else {
		fftLogScale
	}
	
	#Copy power spectrum data to fft global variable for cursor processing
	if {$fftScale =="linear"} {
		set fft $spectrumLinear
	} else {
		set fft $spectrumLog
	}
	
	#Update the cursors since the values may have changed since the cursor was moved last
	updateFFTCursor
	
	#High-resolution THD readout
	fft::updateHighRes
	
}

#Draw Linear Y Axis Markings
#----------------
#This procedure is called to annotate the y-axis with linear tick marks.  The maximum value is set by the user.
# The intermediate tick marks are then calculated automatically.
proc fft::fftLinearScale {} {
	variable fftSource
	variable fftYLength
	variable fftYBorder
	variable fftXBorder
	variable fftXLength
	variable linearMax

	#Determine the data source and read out the A/D step size
	#if {$fftSource == "A" } {
	#	set stepConst [lindex $export::exportData 2]
	#} else {
	#	set stepConst [lindex $export::exportData 3]
	#}
	set stepConst [vertical::getStepSize $fftSource]
	
	#Determine the maximum value that can be measured at this vertical sensitivity
	#set maxValue [expr {ceil(512.0*$stepConst)}]
	set maxValue $linearMax
	
	#Update the Y-Axis Tick Marks
	.fft.display delete fftYAxis
	for {set i 0} {$i <= 10} {incr i} {
		#set y [expr {$fftYBorder+$fftYLength-($fftYLength*$i/10.0)}]
		set y [expr {$fftYBorder+$fftYLength*($i/10.0)}]
		set label [expr {(10-$i)*($maxValue/10.0)}]
		set label [format "%.3f" $label]
		.fft.display create text	\
			[expr {$fftXBorder-($fftXBorder/2.0)}] $y	\
			-text $label	\
			-fill white	\
			-tag fftYAxis
		.fft.display create line	\
			[expr {$fftXBorder-2}] $y	\
			[expr {$fftXBorder+2}] $y	\
			-fill white	\
			-tag fftYAxis
		.fft.display create line	\
			$fftXBorder $y	\
			[expr $fftXBorder+$fftXLength] $y	\
			-fill grey	\
			-tag fftYAxis	\
			-dash .
	}
	
	#Units for the Y axis
	.fft.display create text \
		[expr {$fftXBorder-($fftXBorder/2.0)}] [expr {$fftYBorder/2.0}]	\
		-text {[V]}	\
		-fill white	\
		-tag fftYAxis
}

#Draw Logarithmic Y Axis Markings
#----------------
#This procedure is called to annotate the y-axis with logarithmic tick marks.  The maximum value fixed at
#60 dB due to the 10-bit vertical sensitivity of the scope.
proc fft::fftLogScale {} {
	variable fftSource
	variable fftYLength
	variable fftYBorder
	variable fftXBorder
	variable fftXLength
	
	#Draw tick marks every 10dB along the y-axis
	.fft.display delete fftYAxis
	for {set i 0} {$i <= 60} {set i [expr {$i+10}]} {
		set y [expr {$fftYBorder+$fftYLength-$fftYLength*($i/60.0)}]
		.fft.display create text	\
			[expr {$fftXBorder-($fftXBorder/2.0)}] $y	\
			-text $i	\
			-fill white	\
			-tag fftYAxis
		.fft.display create line	\
			[expr {$fftXBorder-2}] $y	\
			[expr {$fftXBorder+2}] $y	\
			-fill white	\
			-tag fftYAxis
		.fft.display create line	\
			$fftXBorder $y	\
			[expr $fftXBorder+$fftXLength] $y	\
			-fill grey	\
			-tag fftYAxis	\
			-dash .
	}

	#Units for the Y axis
	.fft.display create text \
		[expr {$fftXBorder-($fftXBorder/2.0)}] [expr {$fftYBorder/2.0}]	\
		-text {[dB]}	\
		-fill white	\
		-tag fftYAxis
	
}

#Mark Frequency Cursor Start Position
#-------------
#The procedure is used by the display when measurement cursor is moved.
#The procedure marks the starting point where the user initially
#grabs the cursor.
proc fft::markFreqStart {cursorTag xPos} {
	variable freqPos
	variable freqStart
	
	#Snapping in case the user grabbed the handle
	set snap [expr {$xPos - $freqPos}]
	set freqPos $xPos
	.fft.display move $cursorTag $snap 0
	#Mark this start postion
	set freqStart $xPos
}

#Move Frequency Cursor
#-------------------
#This procdure is called when the user drags the frequency cursor along the screen.  It updates the position
#of the cursor on the screen and calls the updateFFTCursor routine which updates the measurement readings.
proc fft::moveFreqCursor {xPos} {
	variable freqPos
	variable freqStart
	variable fftXBorder
	variable fftXLength
		
	#Make sure we don't go off the screen
	if { $xPos <= $fftXBorder } { set xPos [expr {$fftXBorder+1}] }
	if { $xPos > [expr {$fftXBorder + $fftXLength}] } {
		set xPos [expr {$fftXBorder + $fftXLength}]
	}
	#Move the cursor on the screen
	set dx [expr {$xPos - $freqStart}]
	set freqStart $xPos
	set freqPos $xPos
	.fft.display move freqCursor $dx 0
	
	fft::updateFFTCursor
}

#Update Frequency Cursor Readings
#--------------------------------------
#This routine is called to update the frequency position reading and the amplitude reading of the frequency
#cursor.  The routine reads the amplitude data from the FFT global array and displays it on the screen.  It
#also calculates and displays the frequency position of the cursor.
proc fft::updateFFTCursor {} {
	variable freqPos
	variable fftXBorder
	variable fftXLength
	variable fftYBorder
	variable fftYLength
	variable fft
	variable fftScale
	variable fftSource
	variable linearMax

		
	#Read out the A/D step size for the selected channel.
	#if {$fftSource == "a" } {
	#	set stepSize [lindex $export::exportData 2]
	#} else {
	#	set stepSize [lindex $export::exportData 3]
	#}
	set stepSize [vertical::getStepSize $fftSource]
		
	#Make sure that the FFT window is still open (in case somebody closes it in the middle of the update)
	if {![info exists fft]} {return}

	#Determine the horizontal position of the cursor
	set xPos [expr {1.0*($freqPos-$fftXBorder)/$fftXLength}]
	
	#Use the horizontal position to read out the corresponding FFT amplitude data
	set fftLength [llength $fft]
	set fftIndex [expr {round($xPos*$fftLength)-1}]
	#Keep the index inside the spectrum when the cursor sits on either edge
	if {$fftIndex < 0} {set fftIndex 0}
	if {$fftIndex > $fftLength-1} {set fftIndex [expr {$fftLength-1}]}
	set fftValue [lindex $fft $fftIndex]
	#Format for 3 decimal places
	set fftValue [format "%.3f" $fftValue]
	
	# THD needs a bin on each side of the fundamental and at least the 2nd harmonic inside the
	# spectrum; otherwise (or on the dB scale) it shows "n/a" instead of an old value or 0 %
	# highest harmonic whose bin and right-hand neighbour are both inside the spectrum
	set thdValue ""
	if {($fft::fftScale != "log") && ($fftIndex >= 1) && ($fftIndex <= $fftLength-2)} {
		set maxHarmonics [expr {($fftLength-2) / $fftIndex + 1}]
		# IS addition, computataion of THD
		set numer [expr {[lindex $fft $fftIndex] + [lindex $fft [expr {$fftIndex + 1}]] + [lindex $fft [expr {$fftIndex - 1}]]}]
		if {($maxHarmonics > 2) && ($numer > 0)} {
			set denom 0
			for {set i 2} {$i < $maxHarmonics} {incr i} {
				# the amplitude is computed by 'integration'(summing up 3 neighboring values) around each harmonics
				set val  [lindex $fft [expr {$fftIndex * $i}]]
				set val1 [lindex $fft [expr {$fftIndex * $i - 1}]]
				set val2 [lindex $fft [expr {$fftIndex * $i + 1}]]
				set denom [expr {$denom + ($val + $val1 + $val2) * ($val + $val1 + $val2)}]
			}
			set thdValue [expr {sqrt($denom) * 100.0 / $numer}]
		}
	}

	if {$thdValue eq ""} {
		set fft::thdArray {}
		set fft::thdIndex -1
		set fft::thd "n/a"
	} else {
		# IS addition, running average over the last 10 captures at this cursor position
		if {$fftIndex != $fft::thdIndex} {
			set fft::thdArray {}
			set fft::thdIndex $fftIndex
		}
		lappend fft::thdArray $thdValue
		set fft::thdArray [lrange $fft::thdArray end-9 end]
		set avr 0.0
		foreach v $fft::thdArray {set avr [expr {$avr + $v}]}
		set fft::thd [format "%.3f" [expr {$avr / [llength $fft::thdArray]}]]
	}
	#Draw the amplitude cross-hair indicator
	if {$fftScale == "linear"} {
		#set linMax [expr {ceil(512.0*$stepSize)}]
		set linMax $::fft::linearMax
		set h [expr {round($fftYLength+$fftYBorder-($fftValue/$linMax*$fftYLength))}]
	} else {
		set h [expr {$fftYBorder+$fftYLength-$fftYLength*($fftValue/60.0)}]
	}
	.fft.display delete fLevel
	.fft.display create line \
		[expr {$freqPos-3}] $h	\
		[expr {$freqPos+3}] $h	\
		-tag fLevel	\
		-fill green
	
	#Label the cross hair with the amplitude value
	.fft.display delete fValue
	if {$freqPos>[expr {0.75*($fftXLength+$fftXBorder)}]} {
		set textX [expr {$freqPos - 28}]
	} else {
		set textX [expr {$freqPos + 28}]
	}
	.fft.display create text	\
		$textX [expr {$h-7}]	\
		-fill green	\
		-text "$fftValue    THD: $fft::thd"	\
		-tag fValue
		
	#Calculate and display the frequency value
	#set sRate [lindex $export::exportData 4]
	set sRate [timebase::getSamplingRate]
	set fStep [expr {$sRate/(2*($fftLength-1))}]
	set fX [expr {$fStep*$fftIndex}]
	#Format the frequency rate for display purposes
	if {$fX >=1E6} {
		set fX [expr {$fX/1.0E6}]
		set fX [format "%.3f" $fX]
		set fX "$fX MHz"
	} elseif {$fX >=1E3} {
		set fX [expr {$fX/1.0E3}]
		set fX [format "%.3f" $fX]
		set fX "$fX kHz"
	} else {
		set fX [format "%.3f" $fX]
		set fX "$fX Hz"
	}

	.fft.display delete fText
	.fft.display create text	\
		$freqPos [expr {$fftYBorder+$fftYLength+7}]	\
		-fill white	\
		-text $fX	\
		-tag fText
}

proc fft::setMaxScale {} {
	variable linearMax

	set newMax [Dialog_Prompt linMax "New Linear Scale Maximum:"]
	
	if {$newMax == ""} {return}
	
	#27 V at the input; with a 10X or 100X probe the voltages at the probe tip are that much larger
	set probe [set vertical::scopeProbe[string toupper $fft::fftSource]]
	set limit [expr {27.0*$probe}]
	#"nan" passes "string is double" but can't be compared (a Tcl error); 0 or a negative value
	#was ignored without a message
	if {[string is double -strict $newMax] && ![catch {expr {$newMax > 0}} positive] && $positive} {
		if {$newMax <= $limit} {
			set linearMax $newMax
		} else {
			tk_messageBox	\
				-title "Invalid Scale Setting"	\
				-default ok	\
				-message "Maximum scale value is [format %g $limit] V."	\
				-type ok	\
				-icon warning	\
				-parent .fft
			set linearMax $limit
		}
	} else {
		tk_messageBox	\
			-title "Invalid Scale Setting"	\
			-default ok	\
			-message "Scale maximum must be a number above 0 V, at most [format %g $limit] V."	\
			-type ok	\
			-icon warning	\
			-parent .fft
	}
	
	fft::fftLinearScale


}

# fft::resetHighRes
#
# Starts the high-resolution THD average again (Restart button, or a setting changed)
proc fft::resetHighRes {} {
	variable hrAcc {}
	variable hrDoneText ""
	variable hrText [expr {$fft::hrEnable ? "Waiting for a capture..." : "Off"}]
}

# fft::hrPrepare
#
# The first 2^k samples (1024 at most) of a list of voltages, with the mean removed and a 4-term
# Blackman-Harris window applied (leakage of a tone is below -92 dB four bins away from it).
# Returns {windowed samples, sum of the window weights}, or "" for fewer than 64 samples.
proc fft::hrPrepare {volts} {
	variable hrWindows

	set n 1024
	while {$n > [llength $volts]} {set n [expr {$n/2}]}
	if {$n < 64} {return ""}
	set volts [lrange $volts 0 [expr {$n-1}]]
	if {![dict exists $hrWindows $n]} {
		set weights {}
		for {set i 0} {$i < $n} {incr i} {
			set a [expr {2*$::pi*$i/$n}]
			lappend weights [expr {0.35875 - 0.48829*cos($a) + 0.14128*cos(2*$a) - 0.01168*cos(3*$a)}]
		}
		dict set hrWindows $n [list $weights [tcl::mathop::+ {*}$weights]]
	}
	lassign [dict get $hrWindows $n] weights sum
	set mean [expr {[tcl::mathop::+ {*}$volts]/double($n)}]
	return [list [lmap v $volts w $weights {expr {($v-$mean)*$w}}] $sum]
}

# fft::hrFundamental
#
# Position of the largest spectral peak of windowed samples, in FFT bins (fractional: the
# centroid of the peak), or "" if there is none clear of DC and of the Nyquist frequency.
proc fft::hrFundamental {windowed} {
	set n [llength $windowed]
	set power {}
	foreach bin [lrange [::math::fourier::dft $windowed] 0 [expr {$n/2}]] {
		lassign $bin re im
		lappend power [expr {$re*$re + $im*$im}]
	}
	set peak 0
	set best 0.0
	for {set k 4} {$k <= $n/2-4} {incr k} {
		if {[lindex $power $k] > $best} {
			set best [lindex $power $k]
			set peak $k
		}
	}
	if {!$peak} {return ""}
	set weighted 0.0
	set total 0.0
	for {set k [expr {$peak-3}]} {$k <= $peak+3} {incr k} {
		set p [lindex $power $k]
		set weighted [expr {$weighted + $k*$p}]
		set total [expr {$total + $p}]
	}
	return [expr {$weighted/$total}]
}

# fft::hrTone
#
# Complex amplitude {re im} of the component at "bin" (FFT bins, fractional) of windowed samples:
# the sum of sample x exp(-j 2 pi bin i/n).  The rotation is advanced by recurrence instead of
# calling cos and sin for every sample.
proc fft::hrTone {windowed bin} {
	set step [expr {2*$::pi*$bin/[llength $windowed]}]
	set cd [expr {cos($step)}]
	set sd [expr {sin($step)}]
	set c 1.0
	set s 0.0
	set re 0.0
	set im 0.0
	foreach v $windowed {
		set re [expr {$re + $v*$c}]
		set im [expr {$im - $v*$s}]
		set t [expr {$c*$cd - $s*$sd}]
		set s [expr {$s*$cd + $c*$sd}]
		set c $t
	}
	return [list $re $im]
}

# fft::hrHarmonics
#
# Fundamental and harmonics 2..maxH of prepared samples (fft::hrPrepare) for a fundamental at "bin".
# Returns {amplitude phase harmonics}: the fundamental's amplitude (volts) and phase, and one {re im}
# per harmonic relative to the fundamental (amplitude 1, phase 0), which is the same in every capture
# whatever the phase the capture started at.  "" stands for a harmonic too close to the Nyquist
# frequency.  Returns "" without a fundamental.
proc fft::hrHarmonics {prepared bin maxH} {
	lassign $prepared windowed sum
	set n [llength $windowed]
	lassign [fft::hrTone $windowed $bin] re1 im1
	set amp1 [expr {hypot($re1, $im1)}]
	if {$amp1 <= 0} {return ""}
	set phase [expr {atan2($im1, $re1)}]
	set harmonics {}
	for {set h 2} {$h <= $maxH} {incr h} {
		if {$h*$bin > $n/2 - 4} {
			lappend harmonics ""
			continue
		}
		lassign [fft::hrTone $windowed [expr {$h*$bin}]] re im
		#Turn back by h times the fundamental's phase and scale to the fundamental
		set c [expr {cos($h*$phase)}]
		set s [expr {sin($h*$phase)}]
		lappend harmonics [list [expr {($re*$c + $im*$s)/$amp1}] [expr {($im*$c - $re*$s)/$amp1}]]
	}
	return [list [expr {2*$amp1/$sum}] $phase $harmonics]
}

# fft::hrAdd
#
# Adds one capture's harmonics (list of {re im} or "") to running sums {re im power} per harmonic
proc fft::hrAdd {sums harmonics} {
	if {![llength $sums]} {set sums [lrepeat [llength $harmonics] {0.0 0.0 0.0}]}
	return [lmap sum $sums value $harmonics {
		if {$value eq ""} {
			set sum
		} else {
			lassign $sum re im power
			lassign $value vr vi
			list [expr {$re+$vr}] [expr {$im+$vi}] [expr {$power + $vr*$vr + $vi*$vi}]
		}
	}]
}

# fft::hrLevels
#
# Averaged harmonic levels from the sums of n captures: one {power found} per harmonic.  With found
# 1, power is the harmonic's power relative to the fundamental (noise removed).  With found 0 the
# harmonic does not stand out of the noise left after averaging, and power is the smallest level
# that would have.
proc fft::hrLevels {sums n} {
	#How far above the noise of the average a harmonic must be: set so that noise alone passes
	#once in 1000 times.  The noise is itself estimated from the n captures, so few captures need a
	#larger margin (999 for 2 captures, 8.8 for 16, 7.3 for 64).
	if {$n >= 2} {
		set margin [expr {($n-1)*(pow(1000.0, 1.0/($n-1)) - 1)}]
	}
	set levels {}
	foreach sum $sums {
		lassign $sum re im power
		set mean [expr {($re*$re + $im*$im)/double($n*$n)}]
		if {$n < 2} {
			lappend levels [list $mean 1]
			continue
		}
		#Variance of the average, from the scatter between the captures
		set variance [expr {max(0.0, $power/$n - $mean)/($n-1)}]
		if {$mean > $margin*$variance} {
			lappend levels [list [expr {$mean - $variance}] 1]
		} else {
			lappend levels [list [expr {$margin*$variance}] 0]
		}
	}
	return $levels
}

# fft::hrColumn
#
# One column of the high-resolution THD table for a set of levels (fft::hrLevels): a text per
# harmonic in dB relative to the fundamental ("<-95" = below what could be seen), then THD in
# percent and in dB.  valid has a 0 for every harmonic that could not be measured.
proc fft::hrColumn {levels valid} {
	set column {}
	set thd 0.0
	set limit 0.0
	set found 0
	foreach level $levels ok $valid {
		if {!$ok} {
			lappend column "-"
			continue
		}
		lassign $level power isFound
		set dB [expr {$power > 1e-20 ? 10*log10($power) : -200.0}]
		if {$isFound} {
			lappend column [format %.1f $dB]
			set thd [expr {$thd + $power}]
			set found 1
		} else {
			lappend column "<[format %.0f $dB]"
			set limit [expr {$limit + $power}]
		}
	}
	if {$found} {
		lappend column [format %.4f [expr {100*sqrt($thd)}]] [format %.1f [expr {10*log10($thd)}]]
	} elseif {$limit > 1e-20} {
		lappend column "<[format %.4f [expr {100*sqrt($limit)}]]" "<[format %.0f [expr {10*log10($limit)}]]"
	} else {
		lappend column "0" "-"
	}
	return $column
}

# fft::updateHighRes
#
# High-resolution THD of the FFT source channel, called for every capture.  Each harmonic (2nd to
# 10th) is measured at its exact frequency, with its phase relative to the fundamental, and these
# values are averaged over hrCount captures: noise averages out, harmonics that are really in the
# signal remain.  With "Subtract reference" the other channel is taken as the circuit's input and
# its harmonics (the generator's own distortion) are subtracted, leaving what the circuit added.
proc fft::updateHighRes {} {
	variable hrAcc
	variable hrDoneText
	variable hrText
	variable hrMaxHarmonic

	if {!$fft::hrEnable} {return}

	set source $fft::fftSource
	set other [expr {$source eq "A" ? "B" : "A"}]
	set useRef $fft::hrReference
	set count $fft::hrCount
	set raw [lrange [lindex $scope::scopeData [expr {$source eq "A" ? 0 : 1}]] 0 1023]
	set prepared [fft::hrPrepare [vertical::sampleVoltages $raw $source]]
	if {$prepared eq ""} {
		set hrAcc {}
		set hrText "No data."
		return
	}
	set preparedRef ""
	if {$useRef} {
		set rawRef [lrange [lindex $scope::scopeData [expr {$other eq "A" ? 0 : 1}]] 0 1023]
		set preparedRef [fft::hrPrepare [vertical::sampleVoltages $rawRef $other]]
	}
	set n [llength [lindex $prepared 0]]

	#The fundamental is the largest peak; with a reference it is taken from there (the cleaner signal)
	if {$preparedRef ne ""} {
		set bin [fft::hrFundamental [lindex $preparedRef 0]]
	} else {
		set bin [fft::hrFundamental [lindex $prepared 0]]
	}
	set measured ""
	if {($bin ne "") && ($bin >= 6)} {
		set measured [fft::hrHarmonics $prepared $bin $hrMaxHarmonic]
	}
	if {($measured eq "") || ([lindex $measured 0] < 4*[vertical::getStepSize $source])} {
		set hrAcc {}
		set hrDoneText ""
		set hrText "No signal found on channel $source.\n\nNeeds at least 6 cycles of a signal\nthat is a few A/D steps high."
		return
	}
	lassign $measured amplitude phase harmonics

	#Start a new average when a setting or the signal has changed
	set signature [list $source $useRef $fft::hrPolarity $count $n [timebase::getSamplingRate]	\
		[vertical::conversionSnapshot A] [vertical::conversionSnapshot B]]
	if {[llength $hrAcc]} {
		set changed [expr {([dict get $hrAcc signature] ne $signature)
			|| (abs($bin - [dict get $hrAcc bin]) > 0.3)
			|| (abs($amplitude/[dict get $hrAcc amplitude] - 1) > 0.1)}]
		if {$changed} {
			set hrAcc {}
			set hrDoneText ""
		}
	}
	if {![llength $hrAcc]} {
		set hrAcc [dict create signature $signature bin $bin amplitude $amplitude captures 0	\
			sumBin 0.0 sumAmplitude 0.0 used 0.0 clipped 0 inverted 0 source {} reference {} added {}]
	}

	#How much of the A/D range the signal uses
	set mid [lindex [vertical::conversionSnapshot $source] 0]
	set low [tcl::mathfunc::min {*}$raw]
	set high [tcl::mathfunc::max {*}$raw]
	dict set hrAcc used [expr {max([dict get $hrAcc used], ($mid-$low)/($mid+0.5), ($high-$mid)/($mid+0.5))}]
	if {($low <= 0) || ($high >= 2*$mid+1)} {dict set hrAcc clipped 1}

	dict incr hrAcc captures
	dict set hrAcc sumBin [expr {[dict get $hrAcc sumBin] + $bin}]
	dict set hrAcc sumAmplitude [expr {[dict get $hrAcc sumAmplitude] + $amplitude}]
	dict set hrAcc source [fft::hrAdd [dict get $hrAcc source] $harmonics]

	if {$preparedRef ne ""} {
		set reference [fft::hrHarmonics $preparedRef $bin $hrMaxHarmonic]
		if {$reference ne ""} {
			lassign $reference refAmplitude refPhase refHarmonics
			#An inverting circuit turns the even harmonics around (relative to its own fundamental);
			#a delay changes nothing.  Auto takes more than a quarter period apart as inverting.
			switch $fft::hrPolarity {
				inverting {set inverted 1}
				normal    {set inverted 0}
				default   {set inverted [expr {cos($phase - $refPhase) < 0}]}
			}
			dict incr hrAcc inverted $inverted
			set added {}
			set h 2
			foreach value $harmonics refValue $refHarmonics {
				if {($value eq "") || ($refValue eq "")} {
					lappend added ""
				} else {
					set sign [expr {($inverted && ($h % 2 == 0)) ? -1 : 1}]
					lappend added [list [expr {[lindex $value 0] - $sign*[lindex $refValue 0]}]	\
						[expr {[lindex $value 1] - $sign*[lindex $refValue 1]}]]
				}
				incr h
			}
			dict set hrAcc reference [fft::hrAdd [dict get $hrAcc reference] $refHarmonics]
			dict set hrAcc added [fft::hrAdd [dict get $hrAcc added] $added]
		}
	}

	#The table
	set captures [dict get $hrAcc captures]
	set meanBin [expr {[dict get $hrAcc sumBin]/$captures}]
	set frequency [expr {$meanBin*[timebase::getSamplingRate]/$n}]
	if {$frequency >= 1000} {
		set frequency "[format %.4f [expr {$frequency/1000.0}]] kHz"
	} else {
		set frequency "[format %.2f $frequency] Hz"
	}
	set valid {}
	foreach value $harmonics {lappend valid [expr {$value ne ""}]}
	set columns [list [fft::hrColumn [fft::hrLevels [dict get $hrAcc source] $captures] $valid]]
	set heading [format "%-6s %9s" "" "Ch $source"]
	if {[llength [dict get $hrAcc added]]} {
		lappend columns [fft::hrColumn [fft::hrLevels [dict get $hrAcc reference] $captures] $valid]
		lappend columns [fft::hrColumn [fft::hrLevels [dict get $hrAcc added] $captures] $valid]
		append heading [format " %9s %9s" "Ch $other" "Added"]
	}
	set lines [list "Channel $source: $captures of $count captures"	\
		"Fundamental $frequency, [format %.3f [expr {[dict get $hrAcc sumAmplitude]/$captures}]] V"	\
		"A/D range used: [format %.0f [expr {100*[dict get $hrAcc used]}]] %[expr {[dict get $hrAcc clipped] ? "  CLIPPING" : ""}]"]
	if {[llength [dict get $hrAcc added]]} {
		lappend lines "Circuit: [expr {2*[dict get $hrAcc inverted] > $captures ? "inverting" : "not inverting"}][expr {$fft::hrPolarity eq "auto" ? " (detected)" : " (set)"}]"
	}
	lappend lines "" $heading
	set labels {}
	for {set h 2} {$h <= $hrMaxHarmonic} {incr h} {lappend labels "H$h dB"}
	lappend labels "THD %" "THD dB"
	set row 0
	foreach label $labels {
		set line [format "%-6s" $label]
		foreach column $columns {append line [format " %9s" [lindex $column $row]]}
		lappend lines $line
		incr row
	}
	set text [join $lines \n]

	if {$captures >= $count} {
		#This average is complete: keep showing it while the next one builds up
		set hrDoneText $text
		set hrAcc {}
		set hrText "$text\n\nNext average: 0 of $count"
	} elseif {$hrDoneText ne ""} {
		set hrText "$hrDoneText\n\nNext average: $captures of $count"
	} else {
		set hrText $text
	}
}
