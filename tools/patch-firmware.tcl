#File: tools/patch-firmware.tcl
#
#Builds a patched CGM-101 firmware file from the original one and a patch list, offline.  Nothing
#is sent to a device; flash the result with tools/flash-firmware.tcl.
#
#  tclsh tools/patch-firmware.tcl Firmware/Mini/Device1-boffin1.patch
#  tclsh tools/patch-firmware.tcl Firmware/Mini/Device1-boffin1.patch -force   (replace a different output file)
#
#A patch list is a Tcl file with these commands (see Firmware/Mini/*.patch):
#
#  base FILE CRC              the original firmware file and its CRC (firmware.tcl's method, 6 hex digits)
#  output FILE                the file to write (default: the patch file's name with .hex)
#  include FILE               the patches of another patch list (same base; its output is ignored)
#  code ADDR OLD NEW COMMENT  replace instructions at byte address ADDR
#  data ADDR OLD NEW COMMENT  replace data (jump table entries, text)
#  ascii TEXT                 the bytes of TEXT with a 0 at the end, for NEW
#
#OLD is the list of bytes expected there (hex), or "free" for flash the original file doesn't use.
#Checks, in this order; any failure writes nothing:
#  - the base file's record checksums and its CRC (so the patch is applied to the file it was made for)
#  - this writer reproduces the base file exactly (so the output differs only where patched)
#  - every patch finds its OLD bytes (or unused flash), no two patches overlap, code is word aligned
#  - the written file, read back, differs from the base in exactly the patched bytes
#Then it lists every patch, disassembled (old and new), and the CRC of the result.

set appDir [file dirname [file dirname [file normalize [info script]]]]

#--- Intel HEX -------------------------------------------------------------------------------------

#Reads a hex file: dict byte address -> value.  Only data and end records (the CGM-101 files have no others).
proc readHex {file} {
	set img [dict create]
	set fd [open $file r]
	set lineNo 0
	set ended 0
	while {[gets $fd line] >= 0} {
		incr lineNo
		set line [string trim $line]
		if {$line eq ""} continue
		if {$ended} {close $fd; error "$file:$lineNo: data after the end record"}
		if {![regexp {^:([0-9A-Fa-f]{2})+$} $line]} {close $fd; error "$file:$lineNo: not a hex record"}
		set bytes [lmap {h l} [split [string range $line 1 end] ""] {scan $h$l %x}]
		set sum 0
		foreach b $bytes {incr sum $b}
		if {$sum % 256} {close $fd; error "$file:$lineNo: checksum error"}
		lassign $bytes len hi lo type
		if {[llength $bytes] != $len + 5} {close $fd; error "$file:$lineNo: wrong length"}
		switch $type {
			0 {
				set a [expr {$hi*256 + $lo}]
				foreach b [lrange $bytes 4 end-1] {
					if {[dict exists $img $a]} {close $fd; error "$file:$lineNo: address [format 0x%04X $a] given twice"}
					dict set img $a $b
					incr a
				}
			}
			1 {set ended 1}
			default {close $fd; error "$file:$lineNo: record type $type not supported"}
		}
	}
	close $fd
	if {!$ended} {error "$file: no end record"}
	return $img
}

#Hex text: 16-byte records on 16-byte boundaries (as the Syscomp files), split where flash is unused
proc hexText {img} {
	set lines {}
	set addrs [lsort -integer [dict keys $img]]
	set i 0
	set n [llength $addrs]
	while {$i < $n} {
		set a [lindex $addrs $i]
		set rec [list [expr {($a>>8) & 255}] [expr {$a & 255}] 0]
		set data {}
		while {($i < $n) && ([lindex $addrs $i] == $a + [llength $data]) && ([llength $data] < 16)
				&& (([llength $data] == 0) || (($a + [llength $data]) % 16 != 0))} {
			lappend data [dict get $img [lindex $addrs $i]]
			incr i
		}
		set rec [list [llength $data] {*}$rec {*}$data]
		set sum 0
		foreach b $rec {incr sum $b}
		lappend rec [expr {(256 - $sum % 256) % 256}]
		lappend lines ":[join [lmap b $rec {format %02X $b}] {}]"
	}
	lappend lines ":00000001FF"
	return "[join $lines \r\n]\r\n"
}

#CRC as firmware::calculateCRC: 128 KB of flash (unused bytes 0xFF), 24-bit, over 16-bit words
proc firmwareCRC {img} {
	set crc 0
	for {set i 0} {$i < 131072} {incr i 2} {
		set lo [expr {[dict exists $img $i] ? [dict get $img $i] : 255}]
		set j [expr {$i+1}]
		set hi [expr {[dict exists $img $j] ? [dict get $img $j] : 255}]
		set a [expr {($crc << 1) & 0x00FFFFFE}]
		set b [expr {($crc & (1<<23)) ? 0x00FFFFFF : 0}]
		set crc [expr {(($a ^ ($hi*256 + $lo)) ^ ($b & 0x0080001B)) & 0x00FFFFFF}]
	}
	return $crc
}

#--- AVR disassembler (enough to review patches) ---------------------------------------------------

#Instruction at byte address a of the byte list in code (which starts at byte address base):
#{text length}
proc disasm {code base a} {
	set i [expr {$a - $base}]
	set w [expr {[lindex $code $i] | ([lindex $code [expr {$i+1}]] << 8)}]
	set n2 [lrange $code [expr {$i+2}] [expr {$i+3}]]
	set next [expr {([llength $n2] == 2) ? ([lindex $n2 0] | ([lindex $n2 1] << 8)) : 0}]
	set d5 [expr {($w >> 4) & 0x1f}]
	set r5 [expr {($w & 0xf) | (($w >> 5) & 0x10)}]
	set K8 [expr {(($w >> 4) & 0xf0) | ($w & 0xf)}]
	set d4 [expr {16 + (($w >> 4) & 0xf)}]
	if {$w == 0} {return {nop 2}}
	if {($w & 0xff00) == 0x0100} {return [list "movw r[expr {(($w>>4)&0xf)*2}],r[expr {($w&0xf)*2}]" 2]}
	foreach {m op} {0x0400 cpc 0x0800 sbc 0x0c00 add 0x1000 cpse 0x1400 cp 0x1800 sub 0x1c00 adc
			0x2000 and 0x2400 eor 0x2800 or 0x2c00 mov 0x9c00 mul} {
		if {($w & 0xfc00) == $m} {
			if {$d5 == $r5} {
				switch $op {add {return [list "lsl r$d5" 2]} adc {return [list "rol r$d5" 2]}
					eor {return [list "clr r$d5" 2]} and {return [list "tst r$d5" 2]}}
			}
			return [list "$op r$d5,r$r5" 2]
		}
	}
	foreach {m op} {0x3000 cpi 0x4000 sbci 0x5000 subi 0x6000 ori 0x7000 andi 0xe000 ldi} {
		if {($w & 0xf000) == $m} {
			set c [expr {($K8 >= 32 && $K8 < 127) ? " '[format %c $K8]'" : ""}]
			return [list [format "%s r%d,0x%02X%s" $op $d4 $K8 $c] 2]
		}
	}
	if {($w & 0xd000) == 0x8000} {
		set q [expr {($w & 7) | (($w >> 7) & 0x18) | (($w >> 8) & 0x20)}]
		set yz [expr {($w & 8) ? "Y" : "Z"}]
		if {$w & 0x200} {return [list [expr {$q ? "std $yz+$q,r$d5" : "st $yz,r$d5"}] 2]}
		return [list [expr {$q ? "ldd r$d5,$yz+$q" : "ld r$d5,$yz"}] 2]
	}
	if {($w & 0xfc00) == 0x9000} {
		set st [expr {$w & 0x200}]
		set low [expr {$w & 0xf}]
		if {$low == 0} {
			return [list [expr {$st ? [format "sts 0x%04X,r%d" $next $d5] : [format "lds r%d,0x%04X" $d5 $next]}] 4]
		}
		set modes {1 Z+ 2 -Z 9 Y+ 10 -Y 12 X 13 X+ 14 -X}
		if {[dict exists $modes $low]} {
			set m [dict get $modes $low]
			return [list [expr {$st ? "st $m,r$d5" : "ld r$d5,$m"}] 2]
		}
		if {!$st} {
			switch $low {4 {return [list "lpm r$d5,Z" 2]} 5 {return [list "lpm r$d5,Z+" 2]}
				6 {return [list "elpm r$d5,Z" 2]} 7 {return [list "elpm r$d5,Z+" 2]} 15 {return [list "pop r$d5" 2]}}
		} else {
			switch $low {15 {return [list "push r$d5" 2]} 4 {return [list "xch Z,r$d5" 2]}
				5 {return [list "las Z,r$d5" 2]} 6 {return [list "lac Z,r$d5" 2]} 7 {return [list "lat Z,r$d5" 2]}}
		}
		return [list [format ".dw 0x%04X" $w] 2]
	}
	if {($w & 0xfe00) == 0x9400} {
		set low [expr {$w & 0xf}]
		set one {0 com 1 neg 2 swap 3 inc 5 asr 6 lsr 7 ror 10 dec}
		if {[dict exists $one $low]} {return [list "[dict get $one $low] r$d5" 2]}
		if {($w & 0xc) == 0xc} {
			set k [expr {((((($w >> 4) & 0x1f) << 1) | ($w & 1)) << 16) | $next}]
			return [list [format "%s 0x%04X" [expr {($w & 2) ? "call" : "jmp"}] [expr {$k*2}]] 4]
		}
		set fixed {0x9409 ijmp 0x9419 eijmp 0x9509 icall 0x9519 eicall 0x9508 ret 0x9518 reti
			0x9588 sleep 0x9598 break 0x95a8 wdr 0x95c8 lpm 0x95d8 elpm 0x95e8 spm 0x95f8 {spm Z+}}
		foreach {v op} $fixed {if {$w == $v} {return [list $op 2]}}
		if {($w & 0xff0f) == 0x9408} {
			set s [expr {($w >> 4) & 7}]
			return [list [lindex [expr {($w & 0x80) ? {clc clz cln clv cls clh clt cli} : {sec sez sen sev ses seh set sei}}] $s] 2]
		}
		if {($w & 0xff0f) == 0x940b} {return [list "des [expr {($w>>4)&0xf}]" 2]}
		return [list [format ".dw 0x%04X" $w] 2]
	}
	if {($w & 0xff00) == 0x9600} {return [list "adiw r[expr {24+(($w>>4)&3)*2}],[expr {($w&0xf)|(($w>>2)&0x30)}]" 2]}
	if {($w & 0xff00) == 0x9700} {return [list "sbiw r[expr {24+(($w>>4)&3)*2}],[expr {($w&0xf)|(($w>>2)&0x30)}]" 2]}
	if {($w & 0xfc00) == 0x9800} {
		return [list [format "%s 0x%02X,%d" [lindex {cbi sbic sbi sbis} [expr {($w>>8)&3}]] [expr {($w>>3)&0x1f}] [expr {$w&7}]] 2]
	}
	if {($w & 0xf000) == 0xb000} {
		set A [expr {($w & 0xf) | (($w >> 5) & 0x30)}]
		return [list [expr {($w & 0x800) ? [format "out 0x%02X,r%d" $A $d5] : [format "in r%d,0x%02X" $d5 $A]}] 2]
	}
	if {($w & 0xe000) == 0xc000} {
		set k [expr {$w & 0xfff}]
		if {$k & 0x800} {set k [expr {$k - 0x1000}]}
		return [list [format "%s 0x%04X" [expr {($w & 0x1000) ? "rcall" : "rjmp"}] [expr {($a + 2 + 2*$k) & 0x3ffff}]] 2]
	}
	if {($w & 0xf800) == 0xf000} {
		#brbs (0xF000-0xF3FF) and brbc (0xF400-0xF7FF)
		set k [expr {($w >> 3) & 0x7f}]
		if {$k & 0x40} {set k [expr {$k - 0x80}]}
		set names [expr {($w & 0x400) ? {brcc brne brpl brvc brge brhc brtc brid} : {brcs breq brmi brvs brlt brhs brts brie}}]
		return [list [format "%s 0x%04X" [lindex $names [expr {$w & 7}]] [expr {$a + 2 + 2*$k}]] 2]
	}
	if {($w & 0xf808) == 0xf800} {
		return [list "[lindex {bld bst sbrc sbrs} [expr {($w>>9)&3}]] r$d5,[expr {$w&7}]" 2]
	}
	return [list [format ".dw 0x%04X" $w] 2]
}

#Listing of a byte list starting at byte address base
proc listing {code base indent} {
	set out {}
	set a $base
	set end [expr {$base + [llength $code]}]
	while {$a < $end} {
		if {$a + 1 >= $end} {
			lappend out [format "%s%04X: %02X" $indent $a [lindex $code [expr {$a-$base}]]]
			break
		}
		lassign [disasm $code $base $a] text len
		if {$a + $len > $end} {set len 2; set text "(instruction continues past the patch)"}
		set hex [join [lmap b [lrange $code [expr {$a-$base}] [expr {$a-$base+$len-1}]] {format %02X $b}]]
		lappend out [format "%s%04X: %-12s %s" $indent $a $hex $text]
		incr a $len
	}
	return [join $out \n]
}

proc dataText {bytes} {
	set hex [join [lmap b $bytes {format %02X $b}]]
	set txt [join [lmap b $bytes {expr {($b >= 32 && $b < 127) ? [format %c $b] : ($b == 10 ? "\\n" : ($b == 13 ? "\\r" : ($b == 0 ? "\\0" : ".")))}}] ""]
	return "$hex  \"$txt\""
}

#--- Patch lists -----------------------------------------------------------------------------------

set ::base ""
set ::baseCRC ""
set ::output ""
set ::patches {}
set ::fileStack {}

proc patchFile {} {lindex $::fileStack end}
proc relPath {f} {
	if {[file pathtype $f] eq "relative"} {return [file normalize [file join [file dirname [patchFile]] $f]]}
	return [file normalize $f]
}
proc parseBytes {what list} {
	set out {}
	foreach b $list {
		if {![regexp {^(0[xX])?[0-9A-Fa-f]{1,2}$} $b]} {error "[patchFile]: $what: '$b' is not a hex byte"}
		lappend out [scan [regsub {^0[xX]} $b ""] %x]
	}
	return $out
}
proc cmd_base {file crc} {
	set f [relPath $file]
	if {![regexp {^[0-9A-Fa-f]{6}$} $crc]} {error "[patchFile]: base CRC must be 6 hex digits"}
	set crc [scan $crc %x]
	if {$::base eq ""} {
		set ::base $f
		set ::baseCRC $crc
	} elseif {($::base ne $f) || ($::baseCRC != $crc)} {
		error "[patchFile]: base $f differs from $::base"
	}
}
proc cmd_output {file} {
	if {[llength $::fileStack] == 1} {set ::output [relPath $file]}
}
proc cmd_include {file} {
	readPatchList [relPath $file]
}
proc addPatch {kind addr old new comment} {
	if {![regexp {^0[xX][0-9A-Fa-f]+$} $addr]} {error "[patchFile]: address '$addr' must be hex (0x...)"}
	set a [scan [string range $addr 2 end] %x]
	set newB [parseBytes "new bytes at $addr" $new]
	if {$old eq "free"} {
		set oldB free
	} else {
		set oldB [parseBytes "old bytes at $addr" $old]
		if {[llength $oldB] != [llength $newB]} {error "[patchFile]: $addr: [llength $oldB] old bytes, [llength $newB] new"}
	}
	if {![llength $newB]} {error "[patchFile]: $addr: no new bytes"}
	if {($kind eq "code") && (($a % 2) || ([llength $newB] % 2))} {error "[patchFile]: $addr: code must be whole words at an even address"}
	lappend ::patches [dict create kind $kind addr $a old $oldB new $newB comment $comment file [file tail [patchFile]]]
}
proc cmd_code {addr old new comment} {addPatch code $addr $old $new $comment}
proc cmd_data {addr old new comment} {addPatch data $addr $old $new $comment}
proc cmd_ascii {text} {
	set out {}
	foreach c [split $text ""] {
		scan $c %c v
		if {$v > 126} {error "[patchFile]: ascii: only plain ASCII text"}
		lappend out [format %02X $v]
	}
	lappend out 00
	return $out
}

proc readPatchList {file} {
	if {$file in $::fileStack} {error "$file includes itself"}
	if {![file exists $file]} {error "patch list not found: $file"}
	lappend ::fileStack $file
	set fd [open $file r]
	set script [read $fd]
	close $fd
	set i [interp create -safe]
	foreach c {base output include code data ascii} {interp alias $i $c {} cmd_$c}
	try {
		$i eval $script
	} finally {
		interp delete $i
	}
	set ::fileStack [lrange $::fileStack 0 end-1]
}

#--- Main ------------------------------------------------------------------------------------------

proc fail {msg} {puts stderr "ERROR: $msg\nNothing was written."; exit 1}

set force [expr {"-force" in $argv}]
set args [lsearch -all -inline -not -exact $argv -force]
if {[llength $args] != 1} {
	puts stderr "usage: tclsh tools/patch-firmware.tcl PATCHLIST \[-force\]"
	exit 2
}
set patchList [file normalize [lindex $args 0]]
if {[catch {readPatchList $patchList} msg]} {fail $msg}
if {$::base eq ""} {fail "$patchList has no base command"}
if {$::output eq ""} {set ::output "[file rootname $patchList].hex"}
puts "Patch list: $patchList"

#1. The base file, and that this writer reproduces it
if {[catch {readHex $::base} img]} {fail $img}
set crc [firmwareCRC $img]
if {$crc != $::baseCRC} {fail [format "%s has CRC %06X, the patch list was made for %06X" $::base $crc $::baseCRC]}
set fd [open $::base rb]; set baseText [read $fd]; close $fd
if {[hexText $img] ne $baseText} {fail "this tool doesn't reproduce $::base byte for byte"}
puts [format "Base: %s, %d bytes at 0x%04X-0x%04X, CRC %06X (as expected)" [file tail $::base] [dict size $img] \
	[tcl::mathfunc::min {*}[dict keys $img]] [tcl::mathfunc::max {*}[dict keys $img]] $crc]

#2. Every patch finds what it expects, no overlaps
set used [dict create]
foreach p $::patches {
	set a [dict get $p addr]
	set n [llength [dict get $p new]]
	for {set k 0} {$k < $n} {incr k} {
		set x [expr {$a+$k}]
		if {[dict exists $used $x]} {fail [format "patches at 0x%04X and 0x%04X overlap at 0x%04X" [dict get $used $x] $a $x]}
		dict set used $x $a
		if {$x >= 0x20000} {fail [format "0x%04X is outside the 128 KB application section" $x]}
		if {[dict get $p old] eq "free"} {
			if {[dict exists $img $x]} {fail [format "0x%04X is not free: the base file has 0x%02X there" $x [dict get $img $x]]}
		} else {
			set want [lindex [dict get $p old] $k]
			if {![dict exists $img $x]} {fail [format "0x%04X: expected 0x%02X, the base file has nothing there" $x $want]}
			if {[dict get $img $x] != $want} {fail [format "0x%04X: expected 0x%02X, the base file has 0x%02X" $x $want [dict get $img $x]]}
		}
	}
}

#3. Apply, write to text, read back, compare
set new $img
foreach p $::patches {
	set a [dict get $p addr]
	foreach b [dict get $p new] {dict set new $a $b; incr a}
}
set text [hexText $new]
set tmp "$::output.tmp"
set fd [open $tmp wb]; puts -nonewline $fd $text; close $fd
if {[catch {readHex $tmp} again]} {file delete $tmp; fail "the written file doesn't read back: $again"}
file delete $tmp
set changed {}
foreach x [lsort -integer -unique [concat [dict keys $img] [dict keys $again]]] {
	set o [expr {[dict exists $img $x] ? [dict get $img $x] : ""}]
	set v [expr {[dict exists $again $x] ? [dict get $again $x] : ""}]
	if {$o ne $v} {lappend changed $x}
}
set expected [lsort -integer [lmap x [dict keys $used] {
	set o [expr {[dict exists $img $x] ? [dict get $img $x] : ""}]
	if {$o eq [dict get $new $x]} continue
	set x
}]]
if {$changed ne $expected} {fail "the file read back differs from the base in other bytes than the patched ones"}
set newCRC [firmwareCRC $again]

#4. Report
foreach p $::patches {
	set a [dict get $p addr]
	puts ""
	puts [format "%s 0x%04X (%d bytes, %s): %s" [dict get $p kind] $a [llength [dict get $p new]] [dict get $p file] [dict get $p comment]]
	if {[dict get $p kind] eq "code"} {
		if {[dict get $p old] eq "free"} {
			puts "  was: unused flash"
		} else {
			puts "  was:"
			puts [listing [dict get $p old] $a "    "]
		}
		puts "  now:"
		puts [listing [dict get $p new] $a "    "]
	} else {
		puts "  was: [expr {[dict get $p old] eq "free" ? "unused flash" : [dataText [dict get $p old]]}]"
		puts "  now: [dataText [dict get $p new]]"
	}
}
puts ""
puts [format "%d bytes differ from %s.  Program now ends at 0x%04X.  CRC %06X." [llength $changed] [file tail $::base] \
	[tcl::mathfunc::max {*}[dict keys $again]] $newCRC]

#5. Write (an existing different file only with -force: it may be the one on the device)
if {[file exists $::output]} {
	set fd [open $::output rb]; set old [read $fd]; close $fd
	if {$old eq $text} {
		puts "[file tail $::output]: already identical, not rewritten."
		exit 0
	}
	if {!$force} {
		puts stderr "ERROR: [file tail $::output] exists and differs.  Use -force to replace it.\nNothing was written."
		exit 1
	}
	puts "[file tail $::output]: replaced."
} else {
	puts "[file tail $::output]: written."
}
set fd [open $::output wb]; puts -nonewline $fd $text; close $fd
