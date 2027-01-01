-- Runs the tests in the pane you used last and tells you how they went. Use it in Script Editor, or in the
-- "Run AppleScript" action of a shortcut, which can have a key or a place in the menu bar.
-- Needs in Kiwi's configuration: macos-applescript-access = full
on run
	tell application "Kiwi"
		set here to current pane
		if busy of here then return "Busy with " & last command of here
		set ran to run command "make test" waiting 60 in here
		if not finished of ran then return "Still running"
		if exit_status of ran is 0 then
			notify "All tests passed." with title "Tests" for here
		else
			notify (get output here from line -1) with title "Tests failed" for here
			focus here
		end if
		return output of ran
	end tell
end run
