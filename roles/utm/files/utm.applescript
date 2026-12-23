-- UTM 을 AppleScript 로 다루는 도우미. utm 역할이 osascript 로 부른다.
-- UTM 의 설정 파일(config.plist)을 직접 고치지 않고 UTM 이 내놓은 스크립트 API 를 쓴다.
-- 파일 형식은 UTM 버전마다 바뀌고, UTM 이 떠 있으면 메모리의 설정으로 덮어쓴다.
--
--   state <vm>                     key=value 줄로 현재 상태를 출력한다.
--   apply <vm> <headless> <serial> 설정을 바꾼다(0/1). VM 이 꺼져 있어야 한다.
--   stop <vm>                      게스트에 전원 끄기를 요청한다(강제로 끄지 않는다).
--   auto-terminate <true|false>    창을 다 닫으면 UTM 을 끝낼지.
on run argv
	set command to item 1 of argv
	tell application "UTM"
		if command is "auto-terminate" then
			set auto terminate to ((item 2 of argv) is "true")
			return "auto_terminate=" & (auto terminate as text)
		end if

		set vmName to item 2 of argv
		if not (exists virtual machine named vmName) then return "missing"
		set vm to virtual machine named vmName

		if command is "state" then
			set c to configuration of vm
			set displayCount to 0
			repeat with d in displays of c
				set displayCount to displayCount + 1
			end repeat
			set ptyCount to 0
			repeat with s in («class SrPt» of c)
				if (interface of s as text) is "ptty" then set ptyCount to ptyCount + 1
			end repeat
			-- 켜져 있는 VM 의 pty 장치 경로(/dev/ttysNNN). 부팅마다 바뀐다.
			set addresses to ""
			repeat with p in serial ports of vm
				if (interface of p as text) is "ptty" then set addresses to addresses & (address of p) & " "
			end repeat
			return "status=" & (status of vm as text) & linefeed & ¬
				"backend=" & (backend of vm as text) & linefeed & ¬
				"displays=" & displayCount & linefeed & ¬
				"pty_serials=" & ptyCount & linefeed & ¬
				"pty_addresses=" & addresses & linefeed & ¬
				"auto_terminate=" & (auto terminate as text)
		else if command is "apply" then
			-- 읽어 온 설정 전체에서 두 항목만 바꿔 돌려준다. 일부 키만 담은 레코드는 UTM 이
			-- 설정 형식으로 받지 않는다(-1700). 나머지 항목(디스크·네트워크)은 읽은 값 그대로다.
			set c to configuration of vm
			set newDisplays to displays of c
			-- 빈 목록을 넘기면 UTM 이 화면 장치를 모두 지운다. 화면이 없으면 창 없이 돈다.
			if (item 3 of argv) is "1" then set newDisplays to {}
			-- "serial ports of c" 는 클래스 이름으로 풀려 늘 빈 목록이 된다. 속성 코드를 쓴다.
			set newSerials to «class SrPt» of c
			if (item 4 of argv) is "1" then
				set hasPty to false
				repeat with s in newSerials
					if (interface of s as text) is "ptty" then set hasPty to true
				end repeat
				-- index 가 없는 항목은 새 포트로 더해진다. 목록에서 빠진 기존 포트는 지워지므로
				-- 기존 포트(index 가 있다)를 그대로 함께 넘긴다.
				if not hasPty then set newSerials to newSerials & {{interface:ptty}}
			end if
			-- "set serial ports of c" 는 같은 이름의 클래스로 풀려 실패한다(-10006). 레코드를 이어
			-- 붙이면 왼쪽 키가 이기므로, 바꿀 두 키를 앞에 두고 나머지를 읽은 설정에서 채운다.
			-- 레코드 리터럴의 "serial ports" 도 클래스 이름으로 풀리므로 속성 코드(SrPt)를 직접 쓴다.
			set c to {displays:newDisplays, «class SrPt»:newSerials} & c
			update configuration of vm with c
			return "applied"
		else if command is "stop" then
			stop vm by request
			return "stopping"
		end if
	end tell
	error "unknown command: " & command
end run
