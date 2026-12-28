@tool
extends RefCounted

static func write(data:Dictionary,path:String) -> Error:
	var temp:=path+".%d.%d.tmp"%[OS.get_process_id(),Time.get_ticks_usec()]
	var f:=FileAccess.open(temp,FileAccess.WRITE)
	if not f:return FileAccess.get_open_error()
	var text:=JSON.stringify(data,"\t",false,true)
	f.store_string(text)
	f.flush()
	var err:=f.get_error()
	f.close()
	if err==OK and FileAccess.get_file_as_string(temp)!=text:err=ERR_FILE_CORRUPT
	if err==OK:err=DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(path))
	if err!=OK:DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
	return err
