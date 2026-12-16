#File: export.tcl
#Syscomp Electronic Design
#Waveform Export Procedures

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

.menubar.tools.toolsMenu add command	\
	-label "Export Waveform (CSV)..."	\
	-command export::exportCSV
.menubar.tools.toolsMenu add separator

namespace eval export {

set exportData {}

}

proc export::exportCSV {} {
	variable exportData
	
	#(the network analyzer checks its own sweep data below)
	if {($::opMode ne "Netalyzer") && ($exportData eq {})} {
	
		tk_messageBox	\
			-message "No Data to Export"	\
			-default ok	\
			-icon warning	\
			-title "Export Warning"	\
			-type ok
			
		return
	}
	
	if {$::opMode=="CircuitGear"} {
		set aData [lindex $exportData 0]
		set bData [lindex $exportData 1]
		#How the samples are converted as of this capture (vertical::conversionSnapshot)
		set snapshotA [lindex $exportData 2]
		set snapshotB [lindex $exportData 3]
		set samplingRate [lindex $exportData 4]
	
		if {![string is double -strict $samplingRate] || ($samplingRate <= 0)} {
			tk_messageBox	\
				-message "The sampling rate of this capture is unknown, nothing was exported."	\
				-default ok	\
				-icon warning	\
				-title "Export Warning"	\
				-type ok
			return
		}
	
		#Calculate the time step per x data point
		set timeStep [expr {1.0/$samplingRate}]
	} elseif {$::opMode=="Netalyzer"} {
		#Only whole points (the lists are filled together, but never write past the shortest)
		set n [expr {min([llength $net::xFreq], [llength $net::yMag], [llength $net::yPhase])}]
		if {$n == 0} {
			tk_messageBox	\
				-message "No sweep data to export.\nRun a sweep first."	\
				-default ok	\
				-icon warning	\
				-title "Export Warning"	\
				-type ok
			return
		}
		set freqData [lrange $net::xFreq 0 $n-1]
		set magData [lrange $net::yMag 0 $n-1]
		#Into the phase axis' range, as the plot shows them (net::wrapPhase): the axis can be changed
		#after the sweep (right-click on the phase plot), and the delay correction could leave a
		#point outside it
		set phaseData [lmap p [lrange $net::yPhase 0 $n-1] {net::wrapPhase $p}]
		set qualityData [lrange $net::quality 0 $n-1]
	} else {
		return
	}
	
	set types {
		{{CSV Files} {.csv}}
	}
	
	set dataFile [tk_getSaveFile	\
		-filetypes $types	\
		-initialfile "Export.csv"	\
		-defaultextension .csv]
	
	if {$dataFile ==""} {return}
	
	if {[catch {open $dataFile w} fileId]} {
		tk_messageBox	\
			-message "Unable to Open File for Writing"	\
			-type ok
		return
	}
	
	if {$::opMode=="CircuitGear"} {
		puts $fileId "Time \[s\],Channel A \[V\],Channel B \[V\]"
		set i 0
		foreach aValue $aData bValue $bData {
			puts -nonewline $fileId [expr {$i*$timeStep}]
			puts -nonewline $fileId ","
			puts -nonewline $fileId [vertical::snapshotVoltage $aValue $snapshotA]
			puts -nonewline $fileId ","
			puts $fileId [vertical::snapshotVoltage $bValue $snapshotB]
			incr i
		}
	} elseif {$::opMode=="Netalyzer"} {
		puts $fileId "Frequency \[Hz\],Magnitude \[dB\],Phase \[deg\],Quality"
		foreach freqValue $freqData magValue $magData phaseValue $phaseData qualityValue $qualityData {
			puts $fileId "$freqValue,$magValue,$phaseValue,$qualityValue"
		}
	}
	
	close $fileId

}