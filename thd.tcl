#File: THD.tcl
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
#The stand-alone THD window (thd::createTHD) was never finished and only shows an empty canvas,
#so open the spectrum window, which calculates THD at the frequency cursor
.menubar.tools.toolsMenu add command	\
	-label "THD Analysis"	\
	-command fft::createFFT
.menubar.tools.toolsMenu add separator

namespace eval thd {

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

}

proc thd::createTHD {} {
	variable fftEnable
	variable fftCanvasSize
	variable fftXBorder
	variable fftXLength
	variable fftYBorder
	variable fftYLength
	variable freqPos

	#Check to see if the FFT windows is already running, if so, raise it
	if {[winfo exists .thd]} {
		wm deiconify .thd
		raise .thd
		return
	}

	#Create the FFT Window
	toplevel .thd
	wm resizable .thd 0 0
	wm title .thd "Frequency Spectrum"

	label .thd.title	\
	-text "THD Analysis"	\
	-font {-weight bold -size 14}

	#Vertical Scale Controls
	frame .thd.scale	\
		-relief groove	\
		-borderwidth 2

	label .thd.scale.title	\
		-text "Vertical Scale"	\
		-font {-weight bold -size 10}

	radiobutton .thd.scale.linear	\
		-text "Linear"	\
		-value "linear"	\
		-variable thd::thdScale


	grid .thd.scale.title -row 0 -column 0 -sticky we
	grid .thd.scale.linear -row 1 -column 0 -sticky w

	canvas .thd.display	\
	-width $fftCanvasSize		\
	-height $fftCanvasSize	\
	-background white


	grid .thd.title -row 0 -column 0 -columnspan 2 -sticky w
	grid .thd.display -row 1 -column 1 -rowspan 4
	grid .thd.scale -row 1 -column 0 -sticky we
	
	bind .thd <Destroy> {puts "destroyed"}

}
