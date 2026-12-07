#File: tools/enter-bootloader.tcl
#
#Puts a CGM-101 into its bootloader by sending only the bootloader command, for when the GUI can't
#get there itself: a firmware that hangs on something the GUI sends at connect (captures, trigger
#or timebase set-up) never reaches Help -> Firmware Upgrade.  Afterwards flash a firmware with
#
#  wish tools/flash-firmware.tcl [Firmware/Mini/....hex]
#
#which connects to the bootloader and flashes the chosen file (Device1-boffin1.hex by default;
#Firmware/Mini/Device1.hex is the original).  Do not open the normal GUI instead: it offers the
#upgrade too, but with Firmware/Mini/Device1.hex.
#
#  tclsh tools/enter-bootloader.tcl              the GUI's port (port.cfg); asks before sending
#  tclsh tools/enter-bootloader.tcl COM8         another port
#  tclsh tools/enter-bootloader.tcl COM8 -yes    without asking
#  tclsh tools/enter-bootloader.tcl COM8 -test   the whole exchange, but the last answer is wrong
#                                                on purpose: the firmware carries on, nothing written
#
#Close the GUI first: the port can only be open in one program.
#
#What happens (docs/CGM-101-firmware.md, "Upgrade path"):
#  1. '*' + newline.  The firmware answers B 0x44 0x29 0x23 CR LF and waits for a line.
#  2. A line starting with the sum of the three bytes (0x90).  Anything else (-test sends an empty
#     line) gives "E" 0x90 "G" ... and the firmware carries on as before, nothing written.
#  3. With 0x90 it answers 'b', writes 0xFF to EEPROM 1021-1023 (the stored firmware CRC; the
#     calibration is not touched) and restarts.  With an invalid CRC the chip stays in its
#     bootloader, also after unplugging, until a firmware has been flashed and verified.
#  4. This script then sends 'i': the bootloader answers *CGM101BOOT.
#Nothing else is sent: no capture, trigger or timebase commands.

set appDir [file dirname [file dirname [file normalize [info script]]]]
set yes [expr {"-yes" in $argv}]
set test [expr {"-test" in $argv}]
set rest [lsearch -all -inline -not -regexp $argv {^-(yes|test)$}]

#The port: argument, or the GUI's setting (on Windows a COM number in %APPDATA%)
if {[llength $rest]} {
	set port [lindex $rest 0]
} else {
	set cfg [expr {$tcl_platform(platform) eq "windows"
		? [file join $env(APPDATA) Syscomp CGR201 port.cfg] : [file join $appDir port.cfg]}]
	if {[catch {open $cfg r} f]} {puts "No port given and no port.cfg found ($cfg)"; exit 1}
	set port [string trim [gets $f]]; close $f
	if {[string is integer -strict $port]} {set port "COM$port"}
}
set portName $port
if {$tcl_platform(platform) eq "windows" && [regexp -nocase {^COM\d+$} $port]} {set port "\\\\.\\[string toupper $port]"}

if {$test} {
	puts "Test on $portName: sends '*', then a wrong answer.  The firmware should answer with an error and carry on."
} elseif {!$yes} {
	puts "This puts the CGM-101 on $portName into its bootloader.  It then stays there, also after"
	puts "unplugging, until a firmware is flashed (wish tools/flash-firmware.tcl)."
	puts -nonewline "Type yes to go on: "
	flush stdout
	if {[string trim [gets stdin]] ne "yes"} {puts "Nothing sent."; exit 1}
}

if {[catch {open $port r+} h]} {puts "Can't open $portName: $h\n(Is the GUI still running?)"; exit 1}
fconfigure $h -mode 230400,n,8,1 -blocking 0 -eofchar {} -translation binary -buffering none

#Waits with the event loop running (a non-blocking write is only sent from it)
proc pause {ms} {after $ms {set ::pauseDone 1}; vwait ::pauseDone}
proc send {bytes} {global h; puts -nonewline $h $bytes; flush $h}
#Reads for up to ms milliseconds, until the received bytes match the regular expression re
proc receive {ms re} {
	global h
	set buf ""
	set end [expr {[clock milliseconds] + $ms}]
	while {[clock milliseconds] < $end} {
		append buf [read $h]
		if {[regexp $re $buf]} break
		pause 10
	}
	return $buf
}
#Reads whatever arrives within ms milliseconds
proc drain {ms} {
	global h
	set buf ""
	set end [expr {[clock milliseconds] + $ms}]
	while {[clock milliseconds] < $end} {
		append buf [read $h]
		pause 10
	}
	return $buf
}
proc show {bytes} {
	if {$bytes eq ""} {return "nothing"}
	set out {}
	foreach c [split $bytes ""] {
		scan $c %c v
		lappend out [expr {($v >= 32 && $v < 127) ? $c : [format "<%02X>" $v]}]
	}
	return [join $out ""]
}

#Whatever is still coming from before (a capture the GUI requested): read and ignore it
pause 300
set old [drain 300]
if {[string length $old]} {puts "(ignored [string length $old] bytes already waiting)"}

#1. The bootloader command
send "*\n"
set reply [receive 2000 {B(...)\r\n}]
if {![regexp {B(...)\r\n} $reply -> challenge]} {
	#Not the firmware's challenge.  If it did get the '*' and the challenge was garbled, it is
	#waiting for a line: a wrong one (empty) lets it carry on
	send "\n"
	puts "No bootloader challenge from $portName.  Received: [show $reply]"
	puts "Sent an empty line, so a firmware waiting for the answer carries on.  Nothing was written."
	close $h
	exit 1
}
binary scan $challenge cu3 b
set sum [expr {([lindex $b 0] + [lindex $b 1] + [lindex $b 2]) & 0xFF}]
puts [format "Challenge: B %02X %02X %02X (sum %02X)" {*}$b $sum]

#2. The answer
if {$test} {
	send "\n"
	set reply [receive 1000 {E.G.*\n}]
	if {[regexp {^E\x90G} $reply]} {
		puts "Wrong answer sent on purpose; the firmware answered [show $reply] and carries on.  Nothing was written."
		close $h
		exit 0
	}
	puts "Wrong answer sent on purpose; unexpected reply: [show $reply]"
	close $h
	exit 1
}
send "[binary format c $sum]\n"
set reply [receive 2000 {b}]
if {[string first b $reply] < 0} {
	puts "No confirmation ('b') from the firmware.  Received: [show $reply]"
	close $h
	exit 1
}
puts "Confirmed: the firmware writes the CRC invalid and restarts into its bootloader."

#3. The restart (the USB chip stays connected, only the processor restarts)
pause 2000
drain 200
send "i\n"
set ident [receive 1500 {\n}]
close $h
if {[string match "*CGM101BOOT*" $ident]} {
	puts "Bootloader answers: [string trim $ident]"
	puts "Now flash a firmware: wish tools/flash-firmware.tcl \[Firmware/Mini/...hex\]"
	exit 0
}
puts "Unexpected answer to 'i' after the restart: [show $ident]"
puts "Try unplugging and reconnecting, then wish tools/flash-firmware.tcl"
exit 1
