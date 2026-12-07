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
#  asm ADDR OLD SOURCE COMMENT  replace with assembled code (see "AVR assembler" below); labels
#                             defined in SOURCE ("name:") are byte addresses, usable in later patches
#  ascii TEXT                 the bytes of TEXT with a 0 at the end, for NEW
#  label NAME                 a label's byte address as 0x.... (for ADDR or an operand)
#  pmword ADDR                the two bytes of a jump table entry for byte address ADDR (word
#                             address, low byte first), for NEW
#
#OLD is the list of bytes expected there (hex), or "free" for flash the original file doesn't use.
#Checks, in this order; any failure writes nothing:
#  - the base file's record checksums and its CRC (so the patch is applied to the file it was made for)
#  - this writer reproduces the base file exactly (so the output differs only where patched); it
#    accepts CRLF and LF files and writes the base file's line ending
#  - every patch finds its OLD bytes (or unused flash), no two patches overlap, code is word aligned,
#    everything is below 64 KB (no extended address records), the output isn't the base file
#  - the written file, read back, differs from the base in exactly the patched bytes, with the
#    patched values
#  - static checks (staticChecks): jump/call/branch targets of new code, original targets and skips
#    into replaced code, original instructions straddling a replaced region
#Then it lists every patch, disassembled (old and new), and the CRC of the result.  The output is
#the checked temporary file renamed, read back once more.
#
#  tclsh tools/patch-firmware.tcl -selftest Firmware/Mini/Device1.hex
#reassembles every instruction of the file and checks fixed encodings and must-reject cases.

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

#Hex text: 16-byte records on 16-byte boundaries (as the Syscomp files), split where flash is unused.
#Lines end with eol: the base file's line ending, so the tool works on CRLF and LF checkouts alike.
proc hexText {img {eol \r\n}} {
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
	return "[join $lines $eol]$eol"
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

#--- AVR assembler (the instructions patches need) -------------------------------------------------
#
#One instruction per line, operands separated by commas, ";" starts a comment, "name:" defines a
#label (global: later patches can use it, see the "label" command).  Values: 0x.., decimal, 'c',
#labels, lo8(v) / hi8(v).  Jump and call targets are byte addresses, as the disassembler prints them.
#.dw v puts a 16-bit word.

set ::labels [dict create]
set ::asmTwo {cpc 0x0400 sbc 0x0800 add 0x0c00 cpse 0x1000 cp 0x1400 sub 0x1800 adc 0x1c00
	and 0x2000 eor 0x2400 or 0x2800 mov 0x2c00 mul 0x9c00}
set ::asmImm {cpi 0x3000 sbci 0x4000 subi 0x5000 ori 0x6000 andi 0x7000 ldi 0xe000}
set ::asmFixed {nop 0x0000 ret 0x9508 reti 0x9518 cli 0x94f8 sei 0x9478 ijmp 0x9409 eijmp 0x9419
	icall 0x9509 eicall 0x9519 sleep 0x9588 wdr 0x95a8}
set ::asmBrbs {brcs breq brmi brvs brlt brhs brts brie}
set ::asmBrbc {brcc brne brpl brvc brge brhc brtc brid}
set ::asmOne {com 0x9400 neg 0x9401 swap 0x9402 inc 0x9403 asr 0x9405 lsr 0x9406 ror 0x9407 dec 0x940a}
proc asmMnemonics {} {
	concat [dict keys $::asmTwo] [dict keys $::asmImm] [dict keys $::asmFixed] [dict keys $::asmOne] $::asmBrbs $::asmBrbc \
		{clr tst lsl rol push pop in out lds sts sbrc sbrs sbic sbis sbi cbi rjmp rcall jmp call .dw}
}
proc asmValue {tok} {
	set tok [string trim $tok]
	if {[regexp {^(lo8|hi8)\((.+)\)$} $tok -> f inner]} {
		set v [asmValue $inner]
		return [expr {$f eq "lo8" ? ($v & 255) : (($v >> 8) & 255)}]
	}
	if {[regexp {^0[xX][0-9A-Fa-f]+$} $tok]} {return [expr {$tok}]}
	if {[regexp {^[0-9]+$} $tok]} {return [scan $tok %d]}
	if {[regexp {^'(.)'$} $tok -> c]} {scan $c %c v; return $v}
	if {[dict exists $::labels $tok]} {return [dict get $::labels $tok]}
	error "unknown value '$tok'"
}
proc asmReg {tok {min 0}} {
	if {![regexp {^[rR]([0-9]+)$} [string trim $tok] -> n] || ($n > 31) || ($n < $min)} {
		error "'$tok' is not a register r$min-r31"
	}
	return [scan $n %d]
}
proc asmRange {what v lo hi} {
	if {($v < $lo) || ($v > $hi)} {error "$what $v out of range $lo..$hi"}
	return $v
}
proc asmSize {mn} {expr {($mn in {lds sts jmp call}) ? 4 : 2}}
#Bytes of one instruction at byte address addr
proc asmInsn {addr mn ops} {
	set n [llength $ops]
	set need [expr {$mn in [concat [dict keys $::asmFixed]] ? 0 : (($mn in {push pop clr tst lsl rol rjmp rcall jmp call .dw} || [dict exists $::asmOne $mn] || $mn in $::asmBrbs || $mn in $::asmBrbc) ? 1 : 2)}]
	if {$n != $need} {error "$mn takes $need operand(s)"}
	lassign $ops a b
	set words {}
	if {[dict exists $::asmFixed $mn]} {
		set words [list [dict get $::asmFixed $mn]]
	} elseif {[dict exists $::asmTwo $mn] || ($mn in {clr tst lsl rol})} {
		set d [asmReg $a]
		set r [expr {$mn in {clr tst lsl rol} ? $d : [asmReg $b]}]
		set alias {clr eor tst and lsl add rol adc}
		set base [dict get $::asmTwo [expr {[dict exists $alias $mn] ? [dict get $alias $mn] : $mn}]]
		set words [list [expr {$base | (($r & 0x10) << 5) | ($d << 4) | ($r & 0xf)}]]
	} elseif {[dict exists $::asmImm $mn]} {
		set d [asmReg $a 16]
		set K [asmRange "constant" [asmValue $b] 0 255]
		set words [list [expr {[dict get $::asmImm $mn] | (($K & 0xf0) << 4) | (($d - 16) << 4) | ($K & 0xf)}]]
	} elseif {[dict exists $::asmOne $mn]} {
		set words [list [expr {[dict get $::asmOne $mn] | ([asmReg $a] << 4)}]]
	} else {
		switch -- $mn {
			push {set words [list [expr {0x920f | ([asmReg $a] << 4)}]]}
			pop  {set words [list [expr {0x900f | ([asmReg $a] << 4)}]]}
			in {
				set A [asmRange "I/O address" [asmValue $b] 0 63]
				set words [list [expr {0xb000 | (($A & 0x30) << 5) | ([asmReg $a] << 4) | ($A & 0xf)}]]
			}
			out {
				set A [asmRange "I/O address" [asmValue $a] 0 63]
				set words [list [expr {0xb800 | (($A & 0x30) << 5) | ([asmReg $b] << 4) | ($A & 0xf)}]]
			}
			lds {set words [list [expr {0x9000 | ([asmReg $a] << 4)}] [asmRange "address" [asmValue $b] 0 0xffff]]}
			sts {set words [list [expr {0x9200 | ([asmReg $b] << 4)}] [asmRange "address" [asmValue $a] 0 0xffff]]}
			sbrc - sbrs {
				set base [expr {$mn eq "sbrc" ? 0xfc00 : 0xfe00}]
				set words [list [expr {$base | ([asmReg $a] << 4) | [asmRange "bit" [asmValue $b] 0 7]}]]
			}
			sbic - sbis - sbi - cbi {
				set base [dict get {cbi 0x9800 sbic 0x9900 sbi 0x9a00 sbis 0x9b00} $mn]
				set A [asmRange "I/O address" [asmValue $a] 0 31]
				set words [list [expr {$base | ($A << 3) | [asmRange "bit" [asmValue $b] 0 7]}]]
			}
			rjmp - rcall {
				set t [asmValue $a]
				if {$t % 2} {error "odd target $t"}
				set off [asmRange "$mn distance (words)" [expr {($t - $addr - 2) / 2}] -2048 2047]
				set words [list [expr {($mn eq "rjmp" ? 0xc000 : 0xd000) | ($off & 0xfff)}]]
			}
			jmp - call {
				set t [asmValue $a]
				if {$t % 2} {error "odd target $t"}
				set kw [asmRange "$mn target (words)" [expr {$t / 2}] 0 0x3fffff]
				set hi [expr {$kw >> 16}]
				set words [list [expr {($mn eq "jmp" ? 0x940c : 0x940e) | (($hi & 0x3e) << 3) | ($hi & 1)}] [expr {$kw & 0xffff}]]
			}
			.dw {set words [list [asmRange "word" [asmValue $a] 0 0xffff]]}
			default {
				if {$mn in $::asmBrbs || $mn in $::asmBrbc} {
					set t [asmValue $a]
					if {$t % 2} {error "odd target $t"}
					set off [asmRange "branch distance (words)" [expr {($t - $addr - 2) / 2}] -64 63]
					set s [expr {$mn in $::asmBrbs ? [lsearch $::asmBrbs $mn] : [lsearch $::asmBrbc $mn]}]
					set words [list [expr {($mn in $::asmBrbs ? 0xf000 : 0xf400) | (($off & 0x7f) << 3) | $s}]]
				} else {
					error "unknown instruction '$mn'"
				}
			}
		}
	}
	set bytes {}
	foreach w $words {lappend bytes [expr {$w & 255}] [expr {($w >> 8) & 255}]}
	return $bytes
}
#Splits a source line into {label mnemonic operands}
proc asmParse {line} {
	#Character constants become numbers first, so ';' and ',' are not taken for a comment or a separator
	while {[regexp -indices {'(.)'} $line all c]} {
		scan [string index $line [lindex $c 0]] %c v
		set line [string replace $line {*}$all $v]
	}
	set line [string trim [regsub {;.*$} $line ""]]
	set label ""
	if {[regexp {^([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$} $line -> label line]} {}
	if {$line eq ""} {return [list $label "" {}]}
	regexp {^(\S+)\s*(.*)$} $line -> mn rest
	set ops {}
	if {[string trim $rest] ne ""} {set ops [lmap o [split $rest ,] {string trim $o}]}
	return [list $label [string tolower $mn] $ops]
}
#Bytes of a block of source at byte address base (two passes, so labels can be used before they are defined)
proc asmBlock {base source} {
	set lines {}
	set addr $base
	foreach line [split $source \n] {
		lassign [asmParse $line] label mn ops
		if {$label ne ""} {
			if {[dict exists $::labels $label]} {error "label $label defined twice"}
			dict set ::labels $label $addr
		}
		if {$mn ne ""} {
			if {$mn ni [asmMnemonics]} {error "unknown instruction '$mn' in: [string trim $line]"}
			lappend lines [list $addr $mn $ops $line]
			incr addr [asmSize $mn]
		}
	}
	set bytes {}
	foreach l $lines {
		lassign $l a mn ops line
		if {[catch {asmInsn $a $mn $ops} b]} {error "[format 0x%04X $a]: [string trim $line]: $b"}
		lappend bytes {*}$b
	}
	return $bytes
}
#Reassembles every instruction of an image that the assembler knows, as the disassembler prints it,
#and compares the bytes: the assembler and the disassembler against compiler output
proc asmSelfTest {img} {
	set top [tcl::mathfunc::max {*}[dict keys $img]]
	set code {}
	for {set a 0} {$a <= $top + 3} {incr a} {lappend code [expr {[dict exists $img $a] ? [dict get $img $a] : 255}]}
	set ok 0; set bad {}; set skipped 0
	set a 0
	while {$a < $top} {
		lassign [disasm $code 0 $a] text len
		set text [regsub {\s+'.'$} $text ""]
		lassign [asmParse $text] - mn ops
		if {$mn in [asmMnemonics] && $mn ne ".dw"} {
			if {[catch {asmInsn $a $mn $ops} b] || ($b ne [lrange $code $a [expr {$a+$len-1}]])} {
				lappend bad [format "0x%04X %s -> %s" $a $text $b]
			} else {
				incr ok
				dict incr ::selfTestSeen $mn
			}
		} else {
			incr skipped
		}
		incr a $len
	}
	return [list $ok $skipped $bad]
}

#Fixed encodings (from the AVR instruction set manual) for -selftest, also of instructions
#Device1.hex doesn't contain: {address mnemonic operands words}
set ::asmVectors {
	{0 sbi {0x04 5} {0x9A25}} {0 cbi {0x04 6} {0x9826}} {0 sbis {0x04 5} {0x9B25}} {0 sbic {0x04 5} {0x9925}}
	{0 sbi {31 7} {0x9AFF}} {0 cbi {0 0} {0x9800}} {0 in {r24 0x3F} {0xB78F}} {0 out {0x3F r23} {0xBF7F}}
	{0 out {0x05 r24} {0xB985}} {0 in {r23 0x0A} {0xB17A}} {0 lds {r24 0x0397} {0x9180 0x0397}}
	{0 sts {0x0391 r24} {0x9380 0x0391}} {0 push {r24} {0x938F}} {0 pop {r24} {0x918F}}
	{0 ldi {r24 'j'} {0xE68A}} {0 ldi {r16 ';'} {0xE30B}} {0 ldi {r16 ','} {0xE20C}} {0 ldi {r31 0xFF} {0xEFFF}}
	{0 ori {r24 0x30} {0x6380}} {0 andi {r24 0xE7} {0x7E87}} {0 subi {r24 0xFF} {0x5F8F}}
	{0 sbci {r24 0xFF} {0x4F8F}} {0 cpi {r24 0x90} {0x3980}} {0 sbrc {r24 4} {0xFD84}} {0 sbrs {r24 1} {0xFF81}}
	{0 cpse {r1 r31} {0x121F}} {0 lsl {r23} {0x0F77}} {0 rol {r22} {0x1F66}} {0 clr {r22} {0x2766}}
	{0 tst {r25} {0x2399}} {0 eor {r16 r17} {0x2701}} {0 mul {r24 r25} {0x9F89}} {0 neg {r24} {0x9581}}
	{0 swap {r24} {0x9582}} {0 asr {r24} {0x9585}} {0 ijmp {} {0x9409}} {0 icall {} {0x9509}}
	{0 sleep {} {0x9588}} {0 wdr {} {0x95A8}} {0 jmp {0x1046} {0x940C 0x0823}} {0 call {0x25D2} {0x940E 0x12E9}}
	{0 jmp {0x3FFFE} {0x940D 0xFFFF}} {0x1000 rjmp {0x1000} {0xCFFF}} {0 rjmp {4096} {0xC7FF}}
	{4098 rjmp {4} {0xC800}} {0x2600 rcall {0x1A30} {0xDA17}} {0x2600 brne {0x2600} {0xF7F9}}
	{0x12A0 brcc {0x12CE} {0xF4B0}} {0 breq {0x80} {0xF1F9}} {0x80 brne {0x02} {0xF601}}
	{0 brlt {0x10} {0xF03C}} {0 brge {0x10} {0xF43C}} {0 brie {0x10} {0xF03F}} {0 brid {0x10} {0xF43F}}
	{0 .dw {0xBEEF} {0xBEEF}}
}
#...and what must be refused: {address mnemonic operands}
set ::asmRejects {
	{0 sbi {32 0}} {0 sbi {0 8}} {0 in {r0 64}} {0 out {64 r0}} {0 ldi {r15 0}} {0 ldi {r16 256}}
	{0 rjmp {4098}} {4100 rjmp {2}} {0 brne {0x82}} {0x82 brne {0}} {0 lds {r0 0x10000}}
	{0 jmp {1}} {0 rjmp {3}} {0 brne {0x11}} {0 push {r32}} {0 ldi {r16 -1}} {0 mov {r1}}
}
proc asmVectorTest {} {
	set bad {}
	foreach c $::asmVectors {
		lassign $c addr mn ops want
		set exp {}
		foreach w $want {lappend exp [expr {$w & 255}] [expr {($w >> 8) & 255}]}
		lassign [asmParse "$mn [join $ops ,]"] - pmn pops
		if {[catch {asmInsn $addr $pmn $pops} got] || ($got ne $exp)} {lappend bad "$mn $ops at $addr: got $got, want $exp"}
	}
	foreach c $::asmRejects {
		lassign $c addr mn ops
		if {![catch {asmInsn $addr $mn $ops} got]} {lappend bad "$mn $ops at $addr: accepted ($got)"}
	}
	return $bad
}

#Static checks of the patched image, against a linear disassembly of the original program:
#  - every jump, call and branch in new code goes to programmed flash below 64 KB, at the start of
#    an instruction (new code, or original code outside the replaced regions);
#  - every original jump, call, branch or skip into a replaced region lands on a new instruction;
#  - no replaced region follows a skip instruction (it would skip something else now), and no
#    original instruction straddles the start or end of a replaced region.
proc staticChecks {img new patches} {
	set top [tcl::mathfunc::max {*}[dict keys $img]]
	set code {}
	for {set a 0} {$a <= $top + 3} {incr a} {lappend code [expr {[dict exists $img $a] ? [dict get $img $a] : 255}]}
	set insn [dict create]
	set a 0
	while {$a < $top} {
		lassign [disasm $code 0 $a] text len
		dict set insn $a [list $text $len]
		incr a $len
	}
	set replaced {}
	set newStart [dict create]
	foreach p $patches {
		if {[dict get $p kind] ne "code"} continue
		set a [dict get $p addr]
		set bytes [dict get $p new]
		set end [expr {$a + [llength $bytes]}]
		if {[dict get $p old] ne "free"} {lappend replaced [list $a $end]}
		for {set x $a} {$x < $end} {} {
			dict set newStart $x [list [lindex [disasm $bytes $a $x] 0] $a $end]
			incr x [lindex [disasm $bytes $a $x] 1]
		}
	}
	set inReplaced {{x} {
		upvar replaced replaced
		foreach r $replaced {if {$x >= [lindex $r 0] && $x < [lindex $r 1]} {return 1}}
		return 0
	}}
	#New code: its targets
	dict for {x info} $newStart {
		lassign $info text
		if {![regexp {^(rjmp|rcall|jmp|call|br[a-z]+) 0x([0-9A-F]+)$} $text -> mn t]} continue
		set t [scan $t %x]
		set where [format "0x%04X %s" $x $text]
		if {$t >= 0x10000} {error "$where: target above 64 KB"}
		if {![dict exists $new $t]} {error "$where: target is unprogrammed flash"}
		if {![dict exists $newStart $t] && !([dict exists $insn $t] && ![apply $inReplaced $t])} {
			error "$where: target is not the start of an instruction"
		}
	}
	#Original code: targets (and skips) into replaced regions, skips before them, straddling
	dict for {x info} $insn {
		if {[apply $inReplaced $x]} continue
		lassign $info text len
		set t ""
		if {[regexp {^(rjmp|rcall|jmp|call|br[a-z]+) 0x([0-9A-F]+)$} $text -> mn tt]} {set t [scan $tt %x]}
		if {[regexp {^(sbrc|sbrs|sbic|sbis|cpse) } $text]} {
			set n [expr {$x + $len}]
			if {[dict exists $insn $n]} {set t [expr {$n + [lindex [dict get $insn $n] 1]}]}
			if {[apply $inReplaced $n]} {error [format "0x%04X %s: skip instruction right before replaced code at 0x%04X" $x $text $n]}
		}
		if {$t ne "" && [apply $inReplaced $t] && ![dict exists $newStart $t]} {
			error [format "0x%04X %s: lands at 0x%04X, inside a new instruction" $x $text $t]
		}
	}
	foreach r $replaced {
		foreach edge $r {
			foreach back {2 4} {
				set b [expr {$edge - $back}]
				if {[dict exists $insn $b] && [lindex [dict get $insn $b] 1] > $back} {
					error [format "original instruction 0x%04X %s straddles 0x%04X, the edge of replaced code" $b [lindex [dict get $insn $b] 0] $edge]
				}
			}
		}
	}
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
proc cmd_asm {addr old source comment} {
	if {![regexp {^0[xX][0-9A-Fa-f]+$} $addr]} {error "[patchFile]: address '$addr' must be hex (0x...)"}
	if {[catch {asmBlock [scan [string range $addr 2 end] %x] $source} bytes]} {error "[patchFile]: asm at $addr: $bytes"}
	addPatch code $addr $old [lmap b $bytes {format %02X $b}] $comment
}
proc cmd_label {name} {
	if {![dict exists $::labels $name]} {error "[patchFile]: label $name not defined (yet)"}
	format 0x%04X [dict get $::labels $name]
}
#The two bytes of a jump table entry (word address, low byte first) for byte address addr
proc cmd_pmword {addr} {
	set w [expr {$addr / 2}]
	list [format %02X [expr {$w & 255}]] [format %02X [expr {$w >> 8}]]
}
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
	foreach c {base output include code data ascii asm label pmword} {interp alias $i $c {} cmd_$c}
	try {
		$i eval $script
	} finally {
		interp delete $i
	}
	set ::fileStack [lrange $::fileStack 0 end-1]
}

#--- Main ------------------------------------------------------------------------------------------

set ::tmpFile ""
proc fail {msg} {
	if {$::tmpFile ne ""} {file delete $::tmpFile}
	puts stderr "ERROR: $msg\nNothing was written."
	exit 1
}

set force [expr {"-force" in $argv}]
#-selftest HEXFILE: reassemble every instruction of a file and compare (checks the assembler)
if {[lindex $argv 0] eq "-selftest"} {
	set img [readHex [lindex $argv 1]]
	lassign [asmSelfTest $img] ok skipped bad
	puts "[lindex $argv 1]: $ok instructions reassembled identically, [llength $bad] differ, $skipped not handled by the assembler"
	foreach b [lrange $bad 0 19] {puts "  $b"}
	puts "checked: [lsort [dict keys $::selfTestSeen]]"
	puts "not in the file: [lsort [lmap m [asmMnemonics] {expr {[dict exists $::selfTestSeen $m] || $m eq ".dw" ? [continue] : $m}}]]"
	set vbad [asmVectorTest]
	puts "fixed encodings: [llength $::asmVectors] checked, [llength $::asmRejects] must-reject cases, [llength $vbad] wrong"
	foreach b $vbad {puts "  $b"}
	exit [expr {[llength $bad] || [llength $vbad] ? 1 : 0}]
}
set args [lsearch -all -inline -not -exact $argv -force]
if {[llength $args] != 1} {
	puts stderr "usage: tclsh tools/patch-firmware.tcl PATCHLIST \[-force\]\n       tclsh tools/patch-firmware.tcl -selftest HEXFILE"
	exit 2
}
set patchList [file normalize [lindex $args 0]]
if {[catch {readPatchList $patchList} msg]} {fail $msg}
if {$::base eq ""} {fail "$patchList has no base command"}
if {$::output eq ""} {set ::output "[file rootname $patchList].hex"}
if {[file normalize $::output] eq [file normalize $::base]} {fail "the output file is the base file $::base"}
puts "Patch list: $patchList"

#1. The base file, and that this writer reproduces it
if {[catch {readHex $::base} img]} {fail $img}
set crc [firmwareCRC $img]
if {$crc != $::baseCRC} {fail [format "%s has CRC %06X, the patch list was made for %06X" $::base $crc $::baseCRC]}
set fd [open $::base rb]; set baseText [read $fd]; close $fd
#CRLF as in the Syscomp files, or LF (a checkout without CRLF conversion)
set eol [expr {[string first \r\n $baseText] >= 0 ? "\r\n" : "\n"}]
if {[hexText $img $eol] ne $baseText} {fail "this tool doesn't reproduce $::base byte for byte"}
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
		if {$x >= 0x10000} {fail [format "0x%04X is above 64 KB: this tool writes no extended address records" $x]}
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
set text [hexText $new $eol]
set tmp "$::output.tmp"
set ::tmpFile $tmp
set fd [open $tmp wb]; puts -nonewline $fd $text; close $fd
if {[catch {readHex $tmp} again]} {fail "the written file doesn't read back: $again"}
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
if {[dict size $again] != [dict size $new]} {fail "the file read back has [dict size $again] bytes, the patched image [dict size $new]"}
dict for {x v} $new {
	if {![dict exists $again $x] || [dict get $again $x] != $v} {fail [format "the file read back has another value at 0x%04X" $x]}
}
#Jump, call and branch targets, and how the patches fit around the original instructions
if {[catch {staticChecks $img $new $::patches} msg]} {fail $msg}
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
	#The same records with other line endings count as identical
	if {[string map {\r\n \n} $old] eq [string map {\r\n \n} $text]} {
		file delete $tmp
		puts "[file tail $::output]: already identical, not rewritten."
		exit 0
	}
	if {!$force} {fail "[file tail $::output] exists and differs.  Use -force to replace it."}
	set verb replaced
} else {
	set verb written
}
#The checked temporary file becomes the output (no second write); then it is read once more
file rename -force $tmp $::output
set fd [open $::output rb]; set final [read $fd]; close $fd
if {$final ne $text} {puts stderr "ERROR: [file tail $::output] doesn't read back as written; don't flash it."; exit 1}
puts "[file tail $::output]: $verb."
