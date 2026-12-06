#File: updateCheck.tcl
#Syscomp Electronic Design Ltd.
#www.syscompdesign.com
#JG
#Copyright 2009 Syscomp Electronic Design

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

package provide updateCheck 1.0
package require http

namespace eval updateCheck  {

set revisionURL "http://www.syscompdesign.com/CGRGUI.txt"
# should be https otherwise it returns this 
# <html>
# <head><title>301 Moved Permanently</title></head>
# <body bgcolor="white">
# <center><h1>301 Moved Permanently</h1></center>
# <hr><center>nginx</center>
# </body>
# </html>
set updateResult 0

set updateCheckEnable 1

}
# updateCheck::updateCheck
#
# Asks the Syscomp web server for the latest version number in the background, with a time limit,
# so a slow or missing internet connection can't hold up the program (the old check waited
# without a limit, at startup).  inform: also report "up to date" / "unable to check".
proc updateCheck::updateCheck {inform} {
	if {[catch {http::geturl $updateCheck::revisionURL -timeout 5000	\
			-command [list updateCheck::gotRevision $inform]} msg]} {
		#No network at all: geturl fails at once
		puts "Unable to check for updates: $msg"
		updateCheck::report $inform ""
	}
}

# updateCheck::gotRevision
#
# Called when the web server answered (or the time limit ran out).  The answer must be a plain
# version number; anything else (an error page, or the HTML page the domain now returns) means
# the check could not be done - it used to be reported as "No updates available".
proc updateCheck::gotRevision {inform token} {
	set result ""
	if {([http::status $token] eq "ok") && ([http::ncode $token] == 200)} {
		set currentRev [string trim [http::data $token]]
		if {([string length $currentRev] <= 10) && [string is double -strict $currentRev]} {
			if {$currentRev > $::softwareVersion} {
				puts "Update available.  Current version $::softwareVersion.  Available $currentRev"
				set result $currentRev
			} else {
				puts "Software up to date.  Current version $::softwareVersion.  Available $currentRev"
				set result 0
			}
		} else {
			puts "Update check: the web server did not return a version number"
		}
	} else {
		puts "Update check failed: [http::status $token] [http::ncode $token]"
	}
	http::cleanup $token
	updateCheck::report $inform $result
}

# updateCheck::report
#
# Tells the user the outcome: "" = unable to check, 0 = up to date, otherwise the newer version
proc updateCheck::report {inform updateResult} {
	set updateCheck::updateResult $updateResult

	if {$updateResult==""} {
		puts "Unable to read software revision from web server."
		if {$inform} {
			tk_messageBox	\
				-default ok	\
				-icon info	\
				-message "Unable to check for updates.\nThe Syscomp update server did not return a version number\n(no internet connection, or the server no longer offers updates)."	\
				-parent .	\
				-title "Connection Error"	\
				-type ok
		}
		return
	}

	if {$updateResult!=0} {
		set answer [tk_messageBox	\
			-default yes	\
			-icon info	\
			-message "A software update is available.\nWould you like to visit the Syscomp website\nto download the latest software?\nCurrent Software Version: $::softwareVersion\nAvailable Software Version: $updateCheck::updateResult"	\
			-parent .	\
			-title "Update Available"	\
			-type yesno]
		if {$answer == "yes"} {
			set url "www.syscompdesign.com"
			if {$::osType == "windows"} {
				set command [list {*}[auto_execok start] {}]
			} elseif {$::osType=="Darwin"} {
				set command [list open]
			} else {
				set command [list xdg-open]
			}
			exec {*}$command $url &
		}
	} else {
		puts "Software is up to date"
		if {$inform} {
			tk_messageBox	\
				-default ok	\
				-icon info	\
				-message "No updates available.\n"	\
				-parent .	\
				-title "Update Available"	\
				-type ok
		}
	}

}

proc updateCheck::readSettings {} {

	#See if there are preferences saved
	if [catch {open update.cfg r} fileId] {
		puts "No update preferences found"
	} else {
		#Only 0 or 1: anything else made the "if" at startup fail
		if {([gets $fileId line] >= 0) && ([string trim $line] in {0 1})} {
			puts "Update preference is $line"
			set updateCheck::updateCheckEnable [string trim $line]
		} else {
			puts "Error reading update preference setting from file."
		}
		close $fileId
	}

}

proc updateCheck::saveSettings {} {

	set fileId [open update.cfg w]
	puts $fileId $updateCheck::updateCheckEnable
	close $fileId

}

.menubar.help.helpMenu add command	\
	-label "Check for update..."	\
	-command {updateCheck::updateCheck 1}
	
.menubar.help.helpMenu add check	\
	-label "Check for updates on startup"	\
	-variable updateCheck::updateCheckEnable	\
	-command updateCheck::saveSettings

updateCheck::readSettings

if {$updateCheck::updateCheckEnable} {
	updateCheck::updateCheck 0
}



