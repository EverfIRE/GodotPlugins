@tool
extends RefCounted
## A preview exposes only paths, differences and a revision token. Never accept
## files or new file contents from a dialog when committing a reviewed plan.
const Transaction=preload("tag_transaction.gd")

static func review(doc,plan:Dictionary,old:String,key:String):
	var response:Dictionary=doc.tag_project.call(doc.catalog,plan.updated,old,key)
	plan.external_checked=true
	for ref in response.get("refs",[]):plan.external.append(ref.label)
	plan.error=response.get("error","跨库预检未完成")
	if not plan.error.is_empty():return
	var external:Array=response.get("files",[])
	if external.is_empty():
		if not plan.external.is_empty():plan.error="存在无法自动迁移的外部引用"
		return
	if doc.dirty or doc.read_error!="" or doc.disk_hash.is_empty():
		plan.error="请先保存或撤销能力库草稿，再预览跨库迁移"
		return
	if FileAccess.get_sha256(doc.path)!=doc.disk_hash:
		plan.error="能力库已被其他窗口修改，请重新加载"
		return
	var issue:String=doc.registration_error(plan.updated)
	if not issue.is_empty():
		plan.error=issue
		return
	plan.migration=true
	plan.diff=[doc.path+" · "+old+" → "+key]
	plan.diff.append_array(response.diff)
	plan.batch=[{"path":doc.path,"hash":doc.disk_hash,"data":plan.updated}]
	plan.batch.append_array(external)
	var revisions:=[plan.operation,doc.stamp]
	for f in plan.batch:
		plan.files.append(f.path)
		revisions.append([f.path,f.hash,JSON.stringify(f.data,"",true,true).sha256_text()])
	plan.token=JSON.stringify(revisions).sha256_text()

static func public_plan(plan:Dictionary)->Dictionary:
	var review:=plan.duplicate()
	review.erase("updated")
	review.erase("batch")
	return review

static func submit(doc,plan:Dictionary,previous:Dictionary)->Dictionary:
	var error:String=plan.error
	if error=="" and (not plan.migration or plan.token=="" or previous!=public_plan(plan)):
		error="预览内容已变化或过期，请重新预览后确认"
	if error!="":return {"ok":false,"error":error,"backup":""}
	var selected:String=doc.ability.get("id","")
	var result:=Transaction.commit(plan.batch)
	if result.ok:
		# A committed multi-document migration has its own on-disk backup.
		# Discard single-document undo entries that could split the batch.
		if not doc.open_catalog(doc.path):
			return {"ok":false,"error":"文件已提交，但无法重新加载能力库，请核对备份清单","backup":result.backup}
		doc.select(doc.find_id(selected))
		if doc.tag_refresh.is_valid():doc.tag_refresh.call(plan.files)
	return result
