"""Generate a mobile-only adapter against the pinned upstream tree, never the checkout."""
from pathlib import Path
import sys

root = Path(sys.argv[1]) / "crates"
def edit(path, pairs):
    text = path.read_text()
    for old, new in pairs:
        assert old in text, old
        text = text.replace(old, new, 1)
    path.write_text(text)

core = root / "uclip-core/src"
edit(core / "storage.rs", [
    ("SCHEMA_VERSION: u32 = 28", "SCHEMA_VERSION: u32 = 29"),
    ("        tx.commit()?;", '''        if version < 29 {
            tx.execute_batch("CREATE TABLE import_receipts(event TEXT PRIMARY KEY, digest TEXT NOT NULL) STRICT;
                CREATE VIEW mobile_history AS SELECT id FROM clips WHERE deleted=0
                ORDER BY pinned DESC,captured_at DESC,sequence DESC,id LIMIT 100;")?;
            tx.pragma_update(None, "user_version", 29)?;
        }
        tx.commit()?;''')])
edit(core / "history.rs", [
    ("true, None, source_app)", "true, None, source_app, None)"),
    ("false, collection_id, None)", "false, collection_id, None, None)"),
    ("    fn save_payload(", '''    pub fn mobile_import(&mut self, payload: ClipPayload, event: String, digest: String) -> Result<(), AppError> {
        self.save_payload(payload, false, None, None, Some((event,digest)))?;
        Ok(())
    }
    fn save_payload('''),
    ("source_app: Option<String>,\n    ) -> Result<Option<ClipVersion>", "source_app: Option<String>,\n        receipt: Option<(String,String)>,\n    ) -> Result<Option<ClipVersion>"),
    ("        if (captured &&", '''        if let Some((event,digest)) = receipt {
            if let Some(old) = tx.query_row("SELECT digest FROM import_receipts WHERE event=?1", [&event], |r|r.get::<_,String>(0)).optional()? {
                return if old == digest { Ok(None) } else { Err(AppError::new(ErrorCode::Conflict)) };
            }
            tx.execute("INSERT INTO import_receipts VALUES(?1,?2)", params![event,digest])?;
        }
        if (captured &&'''),
    ("            return Ok(None);\n        }\n        // Fingerprints", "            return Err(AppError::new(ErrorCode::Excluded));\n        }\n        // Fingerprints"),
    ('let mut filter = String::from("deleted=?");','''let mut filter = String::from("deleted=?");
        if !trash { filter.push_str(" AND id IN (SELECT id FROM mobile_history)"); }'''),
    ("    let unclassified: u32", '''    tx.execute("DELETE FROM clips WHERE deleted=0 AND pinned=0 AND id NOT IN (SELECT id FROM mobile_history) AND (?1 IS NULL OR id<>?1)", [keep])?;
    if tx.query_row("SELECT count(*) FROM clips WHERE deleted=0", [], |r|r.get::<_,i64>(0))? > 100 {
        return Err(AppError::new(ErrorCode::LimitExceeded));
    }
    let unclassified: u32''')])
edit(core / "collections.rs", [("WHERE collection=c.id AND deleted=0", "WHERE collection=c.id AND deleted=0 AND id IN (SELECT id FROM mobile_history)")])
edit(core / "service.rs", [("    pub async fn create_clip_version(", '''    pub async fn mobile_import(&self, payload: crate::ClipPayload, event:String, digest:String) -> Result<(), AppError> {
        self.operation(move |s| s.mobile_import(payload,event,digest)).await
    }
    pub async fn create_clip_version(''')])

runtime = root / "uclip-runtime"
manifest = (runtime / "Cargo.toml").read_text().split("[target.")[0]
(runtime / "Cargo.toml").write_text("\n".join(line for line in manifest.splitlines() if not line.startswith(("image =", "ssh2 ="))))
(runtime / "src/lib.rs").write_text("mod paths; pub mod sync;")
mod = runtime / "src/sync/mod.rs"
source = mod.read_text().replace("mod sftp;", "")
start = source.index("        StoredRemote::Sftp {", source.index("fn validate_stored_remote"))
end = source.index("        StoredRemote::GoogleDrive {", start)
source = source[:start] + "        StoredRemote::Sftp { .. } => return Err(invalid()),\n" + source[end:]
start = source.index("                        StoredRemote::Sftp {",source.index("impl RemoteWorker"))
end = source.index("                        StoredRemote::GoogleDrive {",start)
source = source[:start] + "                        StoredRemote::Sftp { .. } => Err(invalid()),\n" + source[end:]
with (runtime / "Cargo.toml").open("a") as output:
    output.write("\n[target.'cfg(target_os = \"macos\")'.dependencies]\nsecurity-framework = \"3.7\"\n")
mod.write_text(source.replace("dav::endpoint(url)?;",'if !url.starts_with("https://") { return Err(invalid()); } dav::endpoint(url)?;'))
# An iCloud replica may already exist before a desktop group is attached.
edit(core / "replica.rs", [("if join.is_some() && enrolled(&tx)? {", '''if join.is_some() && enrolled(&tx)? && (!matches!(join, Some(crate::SyncJoinMode::Merge)) ||
            tx.query_row("SELECT profile IS NOT NULL FROM replica_state WHERE singleton=1", [], |r|r.get::<_,bool>(0))?) {''')])
edit(mod, [("let profile: Self = serde_json::from_str(&data)",'''#[cfg(target_os="ios")]
        let data = {
            unsafe extern "C" { fn mobile_load(key:*const u8, size:usize, buf:*mut u8) -> usize; }
            let mut buf=vec![0u8;16384];
            let n=unsafe {mobile_load(data.as_ptr(), data.len(), buf.as_mut_ptr())};
            if n==0 || n>buf.len(){return Err(storage())}
            String::from_utf8(buf[..n].to_vec()).map_err(|_|storage())?
        };
        let profile: Self = serde_json::from_str(&data)'''),
        ("        if let Some(mode) = join_mode {",'''        #[cfg(target_os="ios")]
        let encoded = {
            unsafe extern "C" { fn mobile_save(key:*const u8, size:usize, value:*const u8, length:usize) -> bool; }
            let key=Uuid::new_v4().to_string();
            if encoded.len()>16384 || !unsafe {mobile_save(key.as_ptr(),key.len(),encoded.as_ptr(),encoded.len())} {return Err(storage())}
            key
        };
        if let Some(mode) = join_mode {''')])
# Restore must fail atomically instead of evicting another record at capacity.
edit(core / "history.rs", [
    ("        let local_before = if !enrolled {", '''            if !enrolled && !target_deleted && tx.query_row("SELECT count(*) FROM clips WHERE deleted=0", [], |r|r.get::<_,i64>(0))? >= 100 {
                return Err(AppError::new(ErrorCode::LimitExceeded));
            }
        let local_before = if !enrolled {'''),
    ("        if (captured &&", '''        if tx.query_row("SELECT count(*) FROM clips WHERE deleted=0 AND pinned=1", [], |r|r.get::<_,i64>(0))? >= 100 {
            return Err(AppError::new(ErrorCode::LimitExceeded));
        }
        if (captured &&''')])
# Keep the upstream protocol test suite available without the SSH transport.
source = mod.read_text()
source = source[:source.index('    #[test]\n    #[ignore = "requires a disposable SFTP server"]')] + '}\n'
source = source.replace('    fn short_lan_pairing_copies_credentials_and_applies_the_selected_history_mode() {',
                        '    fn short_lan_pairing_webdav_merge() {')
start = source.index('            (\n                "sftp",', source.index('fn short_lan_pairing_webdav_merge'))
end = source.index('        ] {', start)
mod.write_text(source[:start] + source[end:])
with (runtime / "Cargo.toml").open("a") as output:
    output.write('\n[dev-dependencies]\nrustls = { version = "0.23", default-features = false, features = ["ring", "std", "tls12"] }\nrustls-pki-types = "1"\n')
workspace = root.parent / "Cargo.toml"
text = workspace.read_text()
workspace.write_text(text[:text.index('[patch.crates-io]')] + text[text.index('[profile.dev]'):])
# On Darwin, SO_REUSEADDR alone does not allow two wildcard UDP binds.
edit(runtime / "Cargo.toml", [('socket2 = "=0.6.5"', 'socket2 = { version = "=0.6.5", features = ["all"] }')])
edit(runtime / "src/sync/lan.rs", [('    socket.set_reuse_address(true)?;', '''    socket.set_reuse_address(true)?;
    #[cfg(target_vendor = "apple")]
    socket.set_reuse_port(true)?;''')])
# Isolate the two test peers from any running desktop instance.
edit(runtime / "src/sync/lan.rs", [('pub(super) const DISCOVERY_PORTS: [u16; 2] = [41764, 24764];',
    '''#[cfg(not(test))]
pub(super) const DISCOVERY_PORTS: [u16; 2] = [41764, 24764];
#[cfg(test)]
pub(super) const DISCOVERY_PORTS: [u16; 2] = [54761, 54762];''')])
# Accepted Darwin sockets inherit O_NONBLOCK. Wire handshakes use blocking I/O
# with read and write timeouts, while only the discovery listeners should poll.
for file in ("pairing.rs", "lan.rs"):
    edit(runtime / "src/sync" / file, [("listener.accept() {", """listener.accept() {
                        if stream.set_nonblocking(false).is_err() { continue; }""")])
