package require math::fourier
package require BWidget
package require Img
package require Tktable
package require http
package require math::statistics
package require math::complexnumbers

#Run from the program's own folder, wherever it was started from: the other source files,
#images and settings files (port.cfg, bode.cfg, color.cfg ...) are found relative to it
cd [file dirname [file normalize [info script]]]

source main.tcl
