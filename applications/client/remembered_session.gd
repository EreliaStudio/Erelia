extends RefCounted

## Windows user-bound DPAPI storage. Never persist an access token or password.
## Other OSes deliberately have no plaintext fallback.
const Config = preload("res://shared/runtime_config.gd")
const MAX_BYTES := 65536
const WAIT_MS := 10000

static func supported() -> bool:
	return OS.get_name() == "Windows"


static func _path() -> String:
	return "user://oidc-" + (Config.oidc_issuer() + "\n" + Config.oidc_client_id() + "\n" + Config.account_url()).sha256_text() + ".dpapi"


static func forget() -> void:
	for path in [_path(), _path() + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


static func save(parent: Node, token: String) -> bool:
	if not supported() or token.is_empty() or token.length() > 16384:
		return false
	var encrypted := await _transform(parent, token, true)
	if encrypted.is_empty():
		return false
	var file := FileAccess.open(_path() + ".tmp", FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(encrypted)
	var success := file.get_error() == OK
	file.close()
	if success:
		success = DirAccess.rename_absolute(ProjectSettings.globalize_path(_path() + ".tmp"), ProjectSettings.globalize_path(_path())) == OK
	if not success:
		forget()
	return success


static func load_token(parent: Node) -> String:
	if not supported() or not FileAccess.file_exists(_path()):
		return ""
	var file := FileAccess.open(_path(), FileAccess.READ)
	if file == null:
		return ""
	if file.get_length() > MAX_BYTES:
		file.close()
		forget()
		return ""
	var encrypted := file.get_as_text()
	file.close()
	var token := await _transform(parent, encrypted, false)
	if token.is_empty() or token.length() > 16384:
		forget()
		return ""
	return token


static func _transform(parent: Node, value: String, encrypt: bool) -> String:
	# The command is constant, and secrets travel only through redirected pipes.
	# ConvertFrom-SecureString without a key uses current-user Windows DPAPI.
	var command := "$ErrorActionPreference='Stop'; try { $v=[Console]::ReadLine(); "
	if encrypt:
		command += "$r=ConvertFrom-SecureString (ConvertTo-SecureString $v -AsPlainText -Force); "
	else:
		command += "$r=(New-Object System.Net.NetworkCredential('',(ConvertTo-SecureString $v))).Password; "
	command += "[Console]::WriteLine($r); exit 0 } catch { exit 1 }"
	if value.contains("\n") or value.contains("\r") or value.length() > MAX_BYTES:
		return ""
	# Use the system PowerShell executable by absolute path rather than trusting PATH.
	var shell := OS.get_environment("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	var process := OS.execute_with_pipe(shell, PackedStringArray(["-NoLogo", "-NoProfile", "-NonInteractive", "-EncodedCommand", Marshalls.raw_to_base64(command.to_utf16_buffer())]), false)
	if process.is_empty():
		return ""
	var pipe: FileAccess = process["stdio"]
	var pid: int = process["pid"]
	if not pipe.store_line(value):
		OS.kill(pid)
		return ""
	var output := PackedByteArray()
	var deadline := Time.get_ticks_msec() + WAIT_MS
	while Time.get_ticks_msec() < deadline:
		output.append_array(pipe.get_buffer(4096))
		if output.size() > MAX_BYTES:
			OS.kill(pid)
			return ""
		if not OS.is_process_running(pid):
			output.append_array(pipe.get_buffer(4096))
			if OS.get_process_exit_code(pid) != 0 or output.size() > MAX_BYTES:
				return ""
			return output.get_string_from_utf8().strip_edges()
		await parent.get_tree().process_frame
	OS.kill(pid)
	return ""
