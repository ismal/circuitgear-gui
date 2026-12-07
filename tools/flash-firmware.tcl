#File: tools/flash-firmware.tcl
#
#Flashes a chosen firmware file into a CGM-101 with the GUI's own upgrade code (firmware.tcl).
#
#  wish tools/flash-firmware.tcl Firmware/Mini/Device1-boffin5.hex -> that patched firmware
#  wish tools/flash-firmware.tcl Firmware/Mini/Device1.hex        -> back to the original firmware
#
#The file must be given (there is no default: a fixed one went stale and would have downgraded the
#device).  When the connected device reports a newer patch level ('g') than the file's name
#(Device1-boffinN.hex; the original and trigfix count as 0), or the file isn't one of these, the
#dialog says so before anything can be flashed.
#
#It starts the normal GUI, then opens the "Firmware Upgrade" dialog without the version check
#(Help -> Firmware Upgrade refuses a device that already reports V1.2.1), and makes the upgrade
#use the file given here instead of the fixed Firmware/Mini/Device1.hex.  Nothing is sent to the
#device until "Start upgrade" is clicked and confirmed.  A device left in its bootloader
#(*CGM101BOOT) is offered the upgrade by the GUI itself at connect; that one uses this file too.

set appDir [file dirname [file dirname [file normalize [info script]]]]
if {![llength $argv]} {
	set files {}
	foreach f [lsort -dictionary [glob -nocomplain -directory [file join $appDir Firmware Mini] *.hex]] {
		lappend files "  Firmware/Mini/[file tail $f]"
	}
	tk_messageBox -icon info -title "Flash firmware" -message "Give the firmware file to flash:\n\
		wish tools/flash-firmware.tcl Firmware/Mini/<file>.hex\n\nAvailable:\n[join $files \n]\n\nNothing was sent to the device."
	exit 1
}
set hexArg [lindex $argv 0]
set ::flashFile [file normalize [expr {[file pathtype $hexArg] eq "relative" ? [file join $appDir $hexArg] : $hexArg}]]
if {![file exists $::flashFile]} {
	tk_messageBox -icon error -title "Flash firmware" -message "File not found:\n$::flashFile"
	exit 1
}
set argv {}

source [file join $appDir stub.tcl]

#The upgrade always opens ./Firmware/Mini/Device1.hex: use the chosen file instead
rename firmware::openHexFile firmware::_openHexFile
proc firmware::openHexFile {hexFile} {
	firmware::addLog "Firmware file: $::flashFile"
	set ok [firmware::_openHexFile $::flashFile]
	if {$ok} {firmware::addLog [format "File CRC: %06X" [firmware::calculateCRC]]}
	return $ok
}

#The patch level of a file from its name: N for Device1-boffinN.hex, 0 for the original and trigfix,
#"" for any other file
proc flashFileLevel {file} {
	set name [file tail $file]
	if {[regexp {^Device1-boffin(\d+)\.hex$} $name -> n]} {return $n}
	if {$name in {Device1.hex Device1-trigfix.hex}} {return 0}
	return ""
}

#A warning when the file is older than the firmware the device reports, or not a known file
proc flashCheckLevel {} {
	set fileLevel [flashFileLevel $::flashFile]
	set devLevel 0
	if {[info exists usbSerial::firmwarePatch]} {regexp {^BOFFIN (\d+)} $usbSerial::firmwarePatch -> devLevel}
	if {$fileLevel eq ""} {
		set msg "[file tail $::flashFile] is not one of the Firmware/Mini files (Device1.hex,\
			Device1-trigfix.hex, Device1-boffinN.hex).  Make sure it is a CGM-101 firmware."
	} elseif {$fileLevel < $devLevel} {
		set msg "The device runs BOFFIN $devLevel; [file tail $::flashFile] is older\
			([expr {$fileLevel ? "BOFFIN $fileLevel" : "no patch level"}]).  Flashing it is a downgrade."
	} else {
		return
	}
	firmware::addLog "WARNING: $msg"
	tk_messageBox -icon warning -title "Flash firmware" -parent .firmware -message "$msg\n\nNothing is sent until you click Start upgrade."
}

#Once connected, open the upgrade dialog (the GUI opens it by itself for a device in its bootloader)
proc flashOpenDialog {tries} {
	if {[winfo exists .firmware]} {
		catch {firmware::addLog "Will flash: $::flashFile"}
		return
	}
	#In its bootloader (tools/enter-bootloader.tcl): the GUI asks itself whether to upgrade
	if {[string match "*BOOT*" $usbSerial::firmwareIdent]} {
		if {$tries > 0} {after 500 [list flashOpenDialog [expr {$tries-1}]]}
		return
	}
	if {[info exists ::deviceType] && ($::deviceType eq "mini") && [string match "*Connected*" $usbSerial::serialStatus]} {
		firmware::showFirmware 0
		firmware::addLog "Will flash: $::flashFile"
		firmware::addLog "Connected: $usbSerial::firmwareIdent"
		flashCheckLevel
		return
	}
	if {$tries > 0} {
		after 500 [list flashOpenDialog [expr {$tries-1}]]
	} else {
		tk_messageBox -icon error -title "Flash firmware" \
			-message "No CGM-101 connected (device type '[expr {[info exists ::deviceType] ? $::deviceType : "?"}]').\nNothing was sent to the device."
	}
}
after 2000 {flashOpenDialog 20}
