#File: export.tcl
#Syscomp Electronic Design
#Waveform Import Procedures

#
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
	-label "Import CSV Waveform as Reference (0)"	\
	-command import::importGainPhaseAsReferenceCSV0

.menubar.tools.toolsMenu add command	\
	-label "Import CSV Waveform as Reference (1)"	\
	-command import::importGainPhaseAsReferenceCSV1

.menubar.tools.toolsMenu add command	\
	-label "Import CSV Waveform as Reference (2)"	\
	-command import::importGainPhaseAsReferenceCSV2

.menubar.tools.toolsMenu add command	\
	-label "Import CSV Waveform as Reference (3)"	\
	-command import::importGainPhaseAsReferenceCSV3
.menubar.tools.toolsMenu add separator

namespace eval import {

set importData {}

}


proc import::importGainPhaseAsReferenceCSV0 {} {

	import::importGainPhaseAsReferenceCSV 0
}

proc import::importGainPhaseAsReferenceCSV1 {} {

	import::importGainPhaseAsReferenceCSV 1
}

proc import::importGainPhaseAsReferenceCSV2 {} {

	import::importGainPhaseAsReferenceCSV 2
}

proc import::importGainPhaseAsReferenceCSV3 {} {

	import::importGainPhaseAsReferenceCSV 3
}


# import::splitQuoted
#
# Splits a line at sep, except where sep is inside double quotes.  The quotes stay in the fields
# (the caller trims them); "" inside quotes is a quote, as in CSV.
proc import::splitQuoted {line sep} {
	set fields {}
	set field ""
	set quoted 0
	foreach c [split $line ""] {
		if {$c eq "\""} {
			set quoted [expr {!$quoted}]
			append field $c
		} elseif {($c eq $sep) && !$quoted} {
			lappend fields $field
			set field ""
		} else {
			append field $c
		}
	}
	lappend fields $field
	return $fields
}

# import::startsWithNumber
#
# 1 if the first field of a comma-separated line is a number, with a decimal comma or point
# ("1000", "1,5", "1.5e3") or with thousands separators ("1,000", "1,000,000"): a data line.
# A header, title or date ("Frequency", "09.12.2026", "2026-12-09") is not.
proc import::startsWithNumber {parts} {
	set f [string trim [lindex $parts 0] " \""]
	if {[regexp {^[-+]?[1-9]\d{0,2}(,\d{3})+$} $f]} {return 1}
	set f [string map {, .} $f]
	return [expr {[string is double -strict $f] && ![string match -nocase "*n*" $f]}]
}

proc import::importGainPhaseAsReferenceCSV {k} {
	variable importData
	
	set types {
		{{CSV Files} {.csv}}
	}
	
	set dataFile [tk_getOpenFile	\
		-filetypes $types	\
		-defaultextension .csv]
	
	if {$dataFile ==""} {return}

	if {[catch {open $dataFile r} fileId]} {
		tk_messageBox	\
			-message "Unable to Open File for reading"	\
			-type ok
		return
	}

	if {$::opMode=="Netalyzer"} {
		set file_data [read $fileId]
		close $fileId
		set data [split [string map {"\r" ""} $file_data] "\n"]
		set i 0
		set freqData {}
		set magData {}
		set phaseData {}
		set qualityData {}
		set badLine ""
		#A value with a decimal point in a comma-separated data line: the file doesn't use decimal
		#commas, so a comma inside quotes there is a thousands separator ("-1,080" for an unwrapped
		#phase).  Headers, titles and notes don't count (a date "09.12.2026", "Version 2.16").
		set usesPoints 0
		foreach line $data {
			set line [string trim $line]
			if {[string first ";" $line] >= 0 || [string first "\t" $line] >= 0} {continue}
			set parts [import::splitQuoted $line ","]
			if {![import::startsWithNumber $parts]} {continue}
			foreach field $parts {
				if {[regexp {^[-+]?(\d+\.\d*|\.\d+)([eE][-+]?\d+)?$} [string trim $field " \""]]} {
					set usesPoints 1
				}
			}
		}

		#Each line: frequency [Hz] > 0, magnitude [dB], phase [deg] and optionally quality (1 = good).
		#Lines that don't start with a number (headers) are skipped; any other bad line refuses
		#the file, because one text value used to break the plots with an error.
		foreach line $data {
			incr i
			set line [string trim $line]
			if {$line eq ""} {continue}
			#Separator: ";" or tab (as Excel writes with a decimal comma, e.g. "1000;-3,01;-45,2;1",
			#then the commas are decimal points) or else ","
			set fields {}
			if {[string first ";" $line] >= 0} {
				set parts [split [string map {, .} $line] ";"]
			} elseif {[string first "\t" $line] >= 0} {
				set parts [split [string map {, .} $line] "\t"]
			} elseif {[string first "\"" $line] >= 0} {
				#Commas inside quotes are decimal commas ("1000","-3,01","-45,2"): split on the commas
				#outside quotes only (splitting on every comma made 7 fields and refused the file)
				set parts [import::splitQuoted $line ","]
				#A thousands separator ("1,000", "-1,080" from a number format) can't be told from a
				#decimal comma with 3 decimals by itself: refuse such a line rather than read 1 Hz or
				#-1.08 deg.  In a file with decimal commas only the frequency is checked: a gain or phase
				#with 3 decimals ("-3,012", "-45,250") is ordinary there, and a gain read as thousands
				#would be out of range anyway; a phase of thousands of degrees written with a thousands
				#separator in such a file can't be told apart (it is read as a decimal comma).  In a
				#file whose comma-separated data lines have decimal points every field is checked.
				#Not with a lone 0 in front ("0,125" is always a decimal comma).
				#(data lines only: a header or note such as "Points","1,000" or "2026-12-09","1,000"
				#is not checked here; before the data it is skipped further down, after it the file
				#is refused)
				set checked [expr {$usesPoints ? $parts : [lrange $parts 0 0]}]
				if {![import::startsWithNumber $parts]} {set checked {}}
				set thousands 0
				foreach field $checked {
					if {[regexp {^[-+]?[1-9]\d{0,2}(,\d{3})+$} [string trim $field " \""]]} {set thousands 1}
				}
				if {$thousands} {
					set badLine $i
					break
				}
				set parts [lmap field $parts {string map {, .} $field}]
			} else {
				set parts [split $line ","]
			}
			foreach field $parts {lappend fields [string trim $field " \""]}
			#Drop empty trailing fields (a separator at the end of the line)
			while {[llength $fields] && ([lindex $fields end] eq "")} {set fields [lrange $fields 0 end-1]}
			set f [lindex $fields 0]
			if {![string is double -strict $f]} {
				if {[llength $freqData] == 0} {continue}
				set badLine $i
				break
			}
			set m [lindex $fields 1]
			set p [lindex $fields 2]
			set q [lindex $fields 3]
			if {$q eq ""} {set q 1}
			set ok 1
			foreach v [list $f $m $p $q] {
				if {![string is double -strict $v] || [string match -nocase "*n*" $v]} {set ok 0}
			}
			#More than 4 values means the separators were not understood (e.g. decimal commas
			#with comma separators): refuse rather than read the wrong numbers
			if {!$ok || ([llength $fields] > 4) || ($f <= 0) || (abs($m) > 1000) || (abs($p) > 1e6)} {
				set badLine $i
				break
			}
			lappend freqData [expr {double($f)}]
			lappend magData [expr {double($m)}]
			lappend phaseData [expr {double($p)}]
			lappend qualityData [expr {$q == 1 ? 1 : 2}]
		}

		if {$badLine ne ""} {
			tk_messageBox	\
				-icon warning	\
				-title "Import Reference"	\
				-message "Line $badLine of the file is not valid.\nEach line must hold: frequency (Hz, above 0), gain (dB), phase (degrees) and optionally quality, separated by commas (decimal commas only in quoted values, e.g. \"-3,01\"; no thousands separator such as \"1,000\"; in a file with decimal points no comma inside a quoted number such as \"-1,080\"), or by semicolons or tabs (then with decimal commas or points).\nNothing was imported."	\
				-type ok
			return
		}
		if {[llength $freqData] < 2} {
			tk_messageBox	\
				-icon warning	\
				-title "Import Reference"	\
				-message "The file holds fewer than 2 data points.\nNothing was imported."	\
				-type ok
			return
		}
		#set net::xFreq $freqData
		#set net::yMag $magData
		#set net::yPhase $phaseData
		#set net::quality $qualityData
		#set net::referenceEnabled 1
		
		if {$k == 0} {
			set net::refFreq0 $freqData
			set net::refMag0 $magData
			set net::refPhase0 $phaseData
			set net::refQuality0 $qualityData
			set net::referenceEnabled0 1
		} elseif {$k == 1} {
			set net::refFreq1 $freqData
			set net::refMag1 $magData
			set net::refPhase1 $phaseData
			set net::refQuality1 $qualityData
			set net::referenceEnabled1 1
		} elseif {$k == 2} {
			set net::refFreq2 $freqData
			set net::refMag2 $magData
			set net::refPhase2 $phaseData
			set net::refQuality2 $qualityData
			set net::referenceEnabled2 1
		} else {
			set net::refFreq3 $freqData
			set net::refMag3 $magData
			set net::refPhase3 $phaseData
			set net::refQuality3 $qualityData
			set net::referenceEnabled3 1
		}

		# IS addition, the first two lines is just to refresh the main plot and calculate the min/max properly
		#Redraw the whole gain plot (axis range, -NdB line and its crossings) and the phase plot
		net::toggleReference
		net::plotPhase
	} else {
		close $fileId
		tk_messageBox	\
			-icon info	\
			-title "Import Reference"	\
			-message "Reference curves can only be imported in the Network Analyzer."	\
			-type ok
	}
}
