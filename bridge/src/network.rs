use super::*;
use uclip_runtime::sync::SyncService;
static SYNC: Mutex<Option<SyncService>> = Mutex::new(None);

pub fn stop() {
    if let Ok(mut state) = SYNC.lock() {
        if let Some(service) = state.take() {
            service.stop()
        }
    }
}
pub fn request(
    core: &CoreService,
    dir: &std::path::Path,
    op: &str,
    v: &Value,
) -> Result<Value, AppError> {
    if op == "desktopStop" {
        stop();
        return Ok(json!({}));
    }
    let mut guard = SYNC
        .lock()
        .map_err(|_| AppError::new(ErrorCode::Unavailable))?;
    if guard.is_none() {
        *guard = Some(SyncService::start(core.clone(), dir)?)
    }
    let service = guard.as_ref().ok_or_else(invalid)?;
    let status = match op {
        "desktopStatus" => service.live_status()?,
        "desktopPrepare" => {
            let code = field(v, "code")?;
            if code.len() != 8 || !code.bytes().all(|b| b.is_ascii_digit()) {
                return Err(invalid());
            }
            let preview = service.prepare_join(&code)?;
            return Ok(
                json!({"id":preview.id,"verified":preview.verified_on_lan,"remote":preview.remote.is_some()}),
            );
        }
        "desktopJoin" => service.update(UpdateSync::FinishJoin {
            id: field(v, "id")?,
            mode: SyncJoinMode::Merge,
        })?,
        "desktopCancel" => service.update(UpdateSync::CancelJoin {
            id: field(v, "id")?,
        })?,
        "desktopRefresh" => service.update(UpdateSync::SyncRemoteNow)?,
        _ => return Err(invalid()),
    };
    Ok(
        json!({"paired":status.paired,"peers":status.peers,"lan":status.lan_last_sync,"dav":status.remote_last_sync,
 "remote":status.remote.is_some(),"lanError":status.lan_error,"davError":status.remote_error}),
    )
}
