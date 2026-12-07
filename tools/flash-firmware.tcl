#File: tools/flash-firmware.tcl
#
#Flashes a chosen firmware file into a CGM-101 with the GUI's own upgrade code (firmware.tcl).
#
#  wish tools/flash-firmware.tcl                                  -> Firmware/Mini/Device1-boffin1.hex
#  wish tools/flash-firmware.tcl Firmware/Mini/Device1.hex        -> back to the original firmware
#
#It starts the normal GUI, then opens the "Firmware Upgrade" dialog without the version check
#(Help -> Firmware Upgrade refuses a device that already reports V1.2.1), and makes the upgrade
#use the file given here instead of the fixed Firmware/Mini/Device1.hex.  Nothing is sent to the
#device until "Start upgrade" is clicked and confirmed.  A device left in its bootloader
#(*CGM101BOOT) is offered the upgrade by the GUI itself at connect; that one uses this file too.

set appDir [file dirname [file dirname [file normalize [info script]]]]
set hexArg [expr {[llength $argv] ? [lindex $argv 0] : "Firmware/Mini/Device1-boffin1.hex"}]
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
