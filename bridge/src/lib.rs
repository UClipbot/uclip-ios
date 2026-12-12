mod network;
use std::sync::Mutex;
use tokio::runtime::Runtime;
use uclip_core::*;
static SESSION: Mutex<Option<(Runtime, CoreService, std::path::PathBuf)>> = Mutex::new(None);
use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};

fn invalid() -> AppError {
    AppError::new(ErrorCode::InvalidInput)
}
fn field(v: &Value, k: &str) -> Result<String, AppError> {
    v[k].as_str().map(str::to_owned).ok_or_else(invalid)
}

fn dispatch(v: Value) -> Result<Value, AppError> {
    let op = field(&v, "op")?;
    let mut session = SESSION
        .lock()
        .map_err(|_| AppError::new(ErrorCode::Unavailable))?;
    match op.as_str() {
        "open" => {
            if session.is_some() {
                return Err(AppError::new(ErrorCode::Busy));
            }
            let rt = tokio::runtime::Builder::new_current_thread()
                .build()
                .map_err(|_| AppError::new(ErrorCode::Unavailable))?;
            let core = rt.block_on(CoreService::open(field(&v, "path")?.into()))?;
            *session = Some((
                rt,
                core,
                std::path::PathBuf::from(field(&v, "path")?)
                    .parent()
                    .ok_or_else(invalid)?
                    .to_owned(),
            ));
            Ok(json!({}))
        }
        "close" => {
            network::stop();
            if let Some((rt, core, _)) = session.take() {
                rt.block_on(core.shutdown())?
            }
            Ok(json!({}))
        }
        _ => {
            let (rt, core, dir) = session
                .as_ref()
                .ok_or_else(|| AppError::new(ErrorCode::Unavailable))?;
            if op.starts_with("desktop") {
                let (core, dir) = (core.clone(), dir.clone());
                drop(session);
                return network::request(&core, &dir, &op, &v);
            }
            rt.block_on(execute(core, &op, &v))
        }
    }
}

async fn execute(core: &CoreService, op: &str, v: &Value) -> Result<Value, AppError> {
    macro_rules! args {
        () => {
            serde_json::from_value(v["args"].clone()).map_err(|_| invalid())?
        };
    }
    match op {
        "inventory" => {
            core.enroll_replica().await?;
            // CloudKit stores one winning version per identity, including tombstones.
            let mut winners = std::collections::BTreeMap::<ReplicaId, ReplicaStamp>::new();
            for stamp in core.replica_inventory().await? {
                if winners
                    .get(&stamp.id)
                    .is_none_or(|old| stamp.compare_version(old).is_gt())
                {
                    winners.insert(stamp.id.clone(), stamp);
                }
            }
            let stamps = winners.into_values();
            let mut records = Vec::new();
            for stamp in stamps {
                let key = format!(
                    "{}-{}",
                    if stamp.id.kind == ReplicaType::Clip {
                        "clip"
                    } else {
                        "collection"
                    },
                    stamp.id.id
                );
                records.push(json!({"id":key,"stamp":STANDARD.encode(rmp_serde::to_vec_named(&stamp).map_err(|_| invalid())?)}));
            }
            Ok(json!({"items":records}))
        }
        "export" => {
            let stamp: ReplicaStamp =
                rmp_serde::from_slice(&STANDARD.decode(field(v, "stamp")?).map_err(|_| invalid())?)
                    .map_err(|_| invalid())?;
            let entry = core
                .replica_entry(stamp)
                .await?
                .ok_or_else(|| AppError::new(ErrorCode::Conflict))?;
            Ok(
                json!({"data":STANDARD.encode(rmp_serde::to_vec_named(&entry).map_err(|_|invalid())?)}),
            )
        }
        "apply" => {
            let entry: ReplicaEntry =
                rmp_serde::from_slice(&STANDARD.decode(field(v, "data")?).map_err(|_| invalid())?)
                    .map_err(|_| invalid())?;
            if STANDARD.encode(rmp_serde::to_vec_named(&entry.stamp).map_err(|_| invalid())?)
                != field(v, "stamp")?
            {
                return Err(invalid());
            }
            core.apply_replica_entry(entry).await?;
            Ok(json!({}))
        }
        "page" => Ok(json!(
            core.history_window(args!(), v["trash"].as_bool().unwrap_or(false), None)
                .await?
        )),
        "create" => {
            let payload = if let Some(s) = v["text"].as_str() {
                ClipPayload::Text(s.into())
            } else {
                ClipPayload::Image {
                    width: serde_json::from_value(v["width"].clone()).map_err(|_| invalid())?,
                    height: serde_json::from_value(v["height"].clone()).map_err(|_| invalid())?,
                    rgba: STANDARD.decode(field(v, "rgba")?).map_err(|_| invalid())?,
                }
            };
            if v.get("event").is_some() {
                core.mobile_import(payload, field(v, "event")?, field(v, "digest")?)
                    .await?;
                return Ok(json!({}));
            }
            Ok(json!(
                core.create_clip_version(
                    payload,
                    serde_json::from_value(v["collectionId"].clone()).map_err(|_| invalid())?
                )
                .await?
            ))
        }
        "read" => {
            let body = core
                .read_clips_at_revision(vec![field(v, "id")?], field(v, "revision")?)
                .await?;
            Ok(match body {
                ClipPayload::Text(text) => json!({"text":text}),
                ClipPayload::Image {
                    width,
                    height,
                    rgba,
                } => json!({"width":width,"height":height,"rgba":STANDARD.encode(rgba)}),
                ClipPayload::Files(paths) => {
                    json!({"text":paths.iter().filter_map(|p|p.rsplit(['/', '\\']).next()).collect::<Vec<_>>().join("\n")})
                }
            })
        }
        "used" => {
            core.mark_used(field(v, "id")?).await?;
            Ok(json!({}))
        }
        "edit" => {
            core.edit_clip(args!()).await?;
            Ok(json!({}))
        }
        "pin" => Ok(json!(core.change_clip_pin(args!()).await?)),
        "trash" => Ok(json!(core.change_clip_deletion(args!()).await?)),
        "purge" => Ok(json!({"count":core.purge_trash(PurgeTrash::Selected(args!())).await?})),
        "collections" => {
            let groups = core.collections().await?;
            let totals = core.collection_counts().await?;
            if groups.revision != totals.revision {
                return Err(AppError::new(ErrorCode::Conflict));
            }
            let items: Vec<_> = groups
                .items
                .into_iter()
                .map(|group| {
                    json!({
                        "id":group.id, "name":group.name, "revision":group.revision,
                        "itemCount": totals.counts.get(&group.id).copied().unwrap_or(0)
                    })
                })
                .collect();
            Ok(json!({"items":items}))
        }
        "addCollection" => Ok(json!(core.create_collection(args!()).await?)),
        "rename" => Ok(json!(core.rename_collection(args!()).await?)),
        "move" => Ok(json!(core.transfer_clip(args!()).await?)),
        _ => Err(invalid()),
    }
}

/// # Safety
/// Input must be a live NUL-terminated UTF-8 buffer for this call.
#[no_mangle]
pub unsafe extern "C" fn uclip_call(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        if input.is_null() {
            return Err(invalid());
        }
        dispatch(serde_json::from_slice(CStr::from_ptr(input).to_bytes()).map_err(|_| invalid())?)
    })
    .unwrap_or_else(|_| Err(AppError::new(ErrorCode::Unavailable)));
    let reply = match result {
        Ok(data) => json!({"data":data}),
        Err(error) => json!({"error":error}),
    };
    CString::new(reply.to_string()).unwrap().into_raw()
}

/// # Safety
/// Accepts a pointer returned by uclip_call exactly once.
#[no_mangle]
pub unsafe extern "C" fn uclip_free(reply: *mut c_char) {
    if !reply.is_null() {
        drop(CString::from_raw(reply))
    }
}
