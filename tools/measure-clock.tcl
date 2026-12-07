#File: tools/measure-clock.tcl
#
#Measures the CGM-101's sample clock against the PC clock and writes the correction factor to
#clock.cfg, which the GUI reads at connect (timebase::clockFactor in CGRMINI.tcl).
#
#  tclsh tools/measure-clock.tcl                 -> the GUI's port (port.cfg), 60 s
#  tclsh tools/measure-clock.tcl COM8 120        -> another port, longer measurement
#
#Close the GUI first: the port can only be open in one program.  Nothing needs to be connected
#to the inputs.  The CGM-101 runs on the chip's internal 32 MHz RC oscillator, which is a percent
#or two off and differs from unit to unit; every sample rate is off by the same factor.  This
#counts strip chart samples (code D: 32 MHz/1024/626, 20.032 ms) over the measurement time; one
#sample in 60 s is 0.03%.  The factor changes a little with temperature, so measure with the
#device warmed up (connected for some minutes).
#
#Only sends i (identification), X, BD, C and F (strip chart).  Nothing is written to the device.

set appDir [file dirname [file dirname [file normalize [info script]]]]
set seconds [expr {[llength $argv] > 1 ? [lindex $argv 1] : 60}]

#The port: argument, or the GUI's setting (on Windows a COM number in %APPDATA%)
if {[llength $argv]} {
	set port [lindex $argv 0]
} else {
	set cfg [expr {$tcl_platform(platform) eq "windows"
		? [file join $env(APPDATA) Syscomp CGR201 port.cfg] : [file join $appDir port.cfg]}]
	if {[catch {open $cfg r} f]} {puts "No port given and no port.cfg found ($cfg)"; exit 1}
	set port [string trim [gets $f]]; close $f
	if {[string is integer -strict $port]} {set port "COM$port"}
}
if {$tcl_platform(platform) eq "windows" && [regexp {^COM\d+$} $port]} {set port "\\\\.\\$port"}

if {[catch {open $port r+} h]} {puts "Can't open $port: $h\n(Is the GUI still running?)"; exit 1}
fconfigure $h -mode 230400,n,8,1 -blocking 0 -eofchar {} -translation binary -buffering none
#Commands sent back to back can be lost: a short pause after each
proc send {cmd} {global h; puts -nonewline $h "$cmd\n"; flush $h; after 50}
after 300; read $h
send i; after 300
set ident [read $h]
if {![string match "*CircuitGear Mini*" $ident]} {
	puts "No CGM-101 on $port (reply: [string trim $ident])"; close $h; exit 1
}
puts "[string trim $ident] on $port, counting strip chart samples for $seconds s ..."

send X; read $h
send BD; send C
set buf ""; set n 0; set first ""; set last ""
set end [expr {[clock milliseconds] + $seconds*1000 + 1000}]
while {[clock milliseconds] < $end} {
	send F
	append buf [read $h]
	set t [clock microseconds]
	#S + 4 bytes per sample, or a single s when there is none
	while {[string length $buf]} {
		set c [string index $buf 0]
		if {$c eq "S"} {
			if {[string length $buf] < 5} break
			incr n; set buf [string range $buf 5 end]
		} else {
			set buf [string range $buf 1 end]
		}
	}
	#From the first second on (the strip chart has started), the count and the time of each poll
	if {$first eq "" && $n > 50} {set first [list $t $n]}
	if {$first ne ""} {set last [list $t $n]}
}
send X; read $h
close $h

if {$first eq "" || [lindex $last 1] - [lindex $first 1] < 100} {puts "Too few samples received ($n)"; exit 1}
set samples [expr {[lindex $last 1] - [lindex $first 1]}]
set elapsed [expr {([lindex $last 0] - [lindex $first 0])/1e6}]
set nominal [expr {31250.0/626}]
set factor [expr {$samples/$elapsed/$nominal}]
puts [format "%d samples in %.3f s: %.4f samples/s, nominal %.4f" $samples $elapsed [expr {$samples/$elapsed}] $nominal]
puts [format "Clock factor %.4f (the sample clock is %.2f%% %s), uncertainty about %.2f%%" \
	$factor [expr {abs($factor-1)*100}] [expr {$factor >= 1 ? "fast" : "slow"}] [expr {100.0*2/$samples}]]
set f [open [file join $appDir clock.cfg] w]
puts $f [format %.4f $factor]
close $f
puts "Written to [file join $appDir clock.cfg]; the GUI uses it from the next connect."
