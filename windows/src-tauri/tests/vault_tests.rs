//! Pruebas del núcleo de Hush para Windows: abrir y guardar KDBX con las garantías de Hush para
//! Mac, historial, papelera y compatibilidad con los archivos que escribe la app de Mac.

use std::path::{Path, PathBuf};

use hush_lib::backup::BackupStore;
use hush_lib::edit::{self, EntryDraft};
use hush_lib::model::{self, EditableField};
use hush_lib::vault::{Credentials, Session, VaultError};
use keepass::db::fields;

const PASSWORD: &str = "correct horse battery staple";

fn creds() -> Credentials {
    Credentials::new(Some(PASSWORD.into()), None)
}

fn draft(title: &str) -> EntryDraft {
    EntryDraft {
        id: None,
        group_id: None,
        kind: "login".into(),
        title: title.into(),
        username: "david".into(),
        password: "s3cret-Password!".into(),
        url: "https://example.com/login".into(),
        notes: "Notas".into(),
        otp: String::new(),
        tags: vec!["trabajo".into()],
        favorite: false,
        expires: None,
        fields: vec![],
    }
}

struct Fixture {
    _dir: tempfile::TempDir,
    path: PathBuf,
    backups: BackupStore,
}

fn fixture() -> Fixture {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Prueba.kdbx");
    let backups = BackupStore::new(dir.path().join("Copias"));
    Fixture { path, backups, _dir: dir }
}

fn reopen(path: &Path) -> Session {
    Session::open(path, creds()).expect("la base se vuelve a abrir")
}

#[test]
fn creates_saves_and_reopens_entries() {
    let f = fixture();
    let mut session = Session::create(&f.path, "Personal", creds()).unwrap();
    assert_eq!(session.name(), "Personal");

    let mut login = draft("GitHub");
    login.otp = "JBSWY3DPEHPK3PXP".into();
    login.favorite = true;
    let login_id = edit::save_entry(&mut session.db, &login).unwrap();

    let mut card = draft("Visa");
    card.kind = "card".into();
    card.fields = vec![
        EditableField { key: "Titular".into(), value: "David López".into(), secret: false },
        EditableField { key: "Número de tarjeta".into(), value: "4111 1111 1111 1234".into(), secret: false },
        EditableField { key: "CVV".into(), value: "123".into(), secret: false },
        EditableField { key: "Mi campo".into(), value: "valor".into(), secret: true },
    ];
    let card_id = edit::save_entry(&mut session.db, &card).unwrap();
    session.save(&f.backups).unwrap();

    let reopened = reopen(&f.path);
    let entry = reopened.db.entry(login_id).unwrap();
    assert_eq!(entry.get(fields::PASSWORD), Some("s3cret-Password!"));
    assert!(entry.fields[fields::PASSWORD].is_protected(), "la contraseña va protegida dentro del archivo");
    assert!(entry.get("otp").unwrap().starts_with("otpauth://totp/"));
    let summary = model::summary(&reopened.db, entry);
    assert!(summary.favorite && summary.totp);
    assert_eq!(summary.host, "example.com");
    assert!(!summary.search.contains("s3cret"), "nunca se busca en contraseñas");

    let card = reopened.db.entry(card_id).unwrap();
    assert_eq!(model::kind_of(&card), "card");
    assert!(card.fields["Número de tarjeta"].is_protected());
    assert!(card.fields["CVV"].is_protected());
    assert!(card.fields["Mi campo"].is_protected());
    assert!(!card.fields["Titular"].is_protected());
    let detail = model::detail(&reopened.db, card);
    assert_eq!(detail.summary.subtitle, "•••• 1234");
    assert!(detail.kind_fields.iter().all(|f| !f.secret || f.value.is_empty()), "los secretos no viajan en el detalle");
}

#[test]
fn wrong_password_and_keyfiles() {
    let f = fixture();
    let keyfile = b"contenido de un archivo de clave cualquiera".to_vec();
    let with_keyfile = Credentials::new(Some(PASSWORD.into()), Some(keyfile.clone()));
    Session::create(&f.path, "Con clave", with_keyfile.clone()).unwrap();

    assert_eq!(Session::open(&f.path, Credentials::new(Some("otra".into()), Some(keyfile.clone()))).err(), Some(VaultError::WrongCredentials));
    assert_eq!(Session::open(&f.path, creds()).err(), Some(VaultError::WrongCredentials), "sin el archivo de clave no abre");
    assert_eq!(Session::open(&f.path, Credentials::default()).err(), Some(VaultError::WrongCredentials));
    assert!(Session::open(&f.path, with_keyfile).is_ok());
}

#[test]
fn edits_keep_history_in_keepass_order_with_the_database_limit() {
    let f = fixture();
    let mut session = Session::create(&f.path, "Historial", creds()).unwrap();
    session.db.meta.history_max_items = Some(3);
    let id = edit::save_entry(&mut session.db, &draft("Banco")).unwrap();

    for n in 1..=5 {
        let mut d = draft("Banco");
        d.id = Some(id.uuid().to_string());
        d.password = format!("clave-{n}");
        // Solo la última versión caduca.
        d.expires = (n == 5).then(|| "2030-01-01".to_string());
        edit::save_entry(&mut session.db, &d).unwrap();
    }
    // Guardar sin cambios no ensucia el historial.
    let mut same = draft("Banco");
    same.id = Some(id.uuid().to_string());
    same.password = "clave-5".into();
    same.expires = Some("2030-01-01".into());
    edit::save_entry(&mut session.db, &same).unwrap();
    session.save(&f.backups).unwrap();

    let reopened = reopen(&f.path);
    let entry = reopened.db.entry(id).unwrap();
    let versions: Vec<&str> = entry.history.as_ref().unwrap().get_entries().iter().map(|v| v.get(fields::PASSWORD).unwrap()).collect();
    assert_eq!(versions, vec!["clave-2", "clave-3", "clave-4"], "del más antiguo al más nuevo, como KeePass");
    assert_eq!(entry.get(fields::PASSWORD), Some("clave-5"));

    // Volver a una versión guarda la actual en el historial.
    let mut session = reopen(&f.path);
    edit::restore_version(&mut session.db, id, 0).unwrap();
    let entry = session.db.entry(id).unwrap();
    assert_eq!(entry.get(fields::PASSWORD), Some("clave-2"));
    assert_ne!(entry.times.expires, Some(true), "la caducidad también vuelve a la de esa versión");
    let last = entry.history.as_ref().unwrap().get_entries().last().unwrap().get(fields::PASSWORD).unwrap();
    assert_eq!(last, "clave-5");
}

#[test]
fn delete_goes_to_the_recycle_bin_first() {
    let f = fixture();
    let mut session = Session::create(&f.path, "Papelera", creds()).unwrap();
    let group = edit::add_group(&mut session.db, "Trabajo", None).unwrap();
    let mut d = draft("Jira");
    d.group_id = Some(group.uuid().to_string());
    let id = edit::save_entry(&mut session.db, &d).unwrap();

    edit::delete_entry(&mut session.db, id).unwrap();
    let bin = model::recycle_bin(&session.db).expect("se crea la papelera");
    assert!(model::in_recycle_bin(&session.db, &session.db.entry(id).unwrap()));

    edit::restore_entry(&mut session.db, id).unwrap();
    assert_eq!(session.db.entry(id).unwrap().parent().id(), group, "vuelve a su grupo de antes");

    edit::delete_entry(&mut session.db, id).unwrap();
    edit::delete_entry(&mut session.db, id).unwrap();
    assert!(session.db.entry(id).is_none(), "desde la papelera se borra del todo");
    assert!(session.db.deleted_objects.contains_key(&id.uuid()));

    edit::delete_group(&mut session.db, group).unwrap();
    assert!(model::is_in_group(&session.db, group, bin));
    edit::empty_recycle_bin(&mut session.db);
    assert!(session.db.group(group).is_none());
    let root = session.db.root().id();
    assert!(edit::delete_group(&mut session.db, root).is_err());
    session.save(&f.backups).unwrap();
    assert!(reopen(&f.path).db.group(bin).is_some());
}

#[test]
fn never_overwrites_a_file_changed_elsewhere_and_keeps_backups() {
    let f = fixture();
    let mut session = Session::create(&f.path, "Seguro", creds()).unwrap();
    edit::save_entry(&mut session.db, &draft("Uno")).unwrap();
    session.save(&f.backups).unwrap();
    assert_eq!(f.backups.backups(&f.path).len(), 1, "copia de la versión anterior antes de guardar");

    // Otra app (el móvil) guarda la base mientras está abierta aquí.
    let mut other = reopen(&f.path);
    edit::save_entry(&mut other.db, &draft("Desde el móvil")).unwrap();
    other.save(&f.backups).unwrap();

    edit::save_entry(&mut session.db, &draft("Dos")).unwrap();
    assert!(session.changed_on_disk());
    assert_eq!(session.save(&f.backups), Err(VaultError::ChangedOnDisk));
    let on_disk = reopen(&f.path);
    assert!(on_disk.db.iter_all_entries().any(|e| e.get(fields::TITLE) == Some("Desde el móvil")), "no se pisa lo del móvil");

    session.reload().unwrap();
    assert!(!session.changed_on_disk());
    assert_eq!(session.db.num_entries(), 2);
}

#[test]
fn changing_the_master_password() {
    let f = fixture();
    let mut session = Session::create(&f.path, "Cambio", creds()).unwrap();
    session.change_credentials(Credentials::new(Some("nueva contraseña larga".into()), None));
    session.save(&f.backups).unwrap();
    assert_eq!(Session::open(&f.path, creds()).err(), Some(VaultError::WrongCredentials));
    assert!(Session::open(&f.path, Credentials::new(Some("nueva contraseña larga".into()), None)).is_ok());
}

/// Archivo escrito por Hush para Mac (KDBXKit): se abre, se cambia y se guarda sin perder nada.
#[test]
fn opens_and_saves_a_vault_written_by_hush_for_mac() {
    let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Tests/BovedaCoreTests/Fixtures/hush-mac.kdbx");
    let f = fixture();
    std::fs::copy(&source, &f.path).unwrap();
    let password = Credentials::new(Some("hush-fixture-password".into()), None);
    let mut session = Session::open(&f.path, password.clone()).unwrap();

    let find = |db: &keepass::Database, title: &str| db.iter_all_entries().find(|e| e.get(fields::TITLE) == Some(title)).map(|e| e.id());
    let github = find(&session.db, "GitHub").expect("entrada de Mac");
    let card = find(&session.db, "Visa").expect("tarjeta de Mac");
    assert_eq!(model::kind_of(&session.db.entry(card).unwrap()), "card");
    let entry = session.db.entry(github).unwrap();
    assert_eq!(entry.get(fields::PASSWORD), Some("mac-password-2"));
    assert!(entry.custom_data.contains_key(model::HIDDEN_FROM_AGENTS_KEY), "la marca de privado de Mac se lee");
    let history_before = entry.history.as_ref().map(|h| h.get_entries().len()).unwrap_or(0);
    assert_eq!(history_before, 2);
    assert_eq!(entry.attachments().count(), 1);

    let mut d = EntryDraft { id: Some(github.uuid().to_string()), ..draft("GitHub") };
    let editable = model::editable(session.db.entry(github).unwrap());
    d.username = editable.username;
    d.password = "windows-password".into();
    d.url = editable.url;
    d.notes = editable.notes;
    d.otp = editable.otp;
    d.tags = editable.tags;
    d.favorite = editable.favorite;
    d.fields = editable.fields;
    edit::save_entry(&mut session.db, &d).unwrap();
    session.save(&f.backups).unwrap();

    if std::env::var("HUSH_WRITE_FIXTURE").is_ok() {
        let target = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Tests/BovedaCoreTests/Fixtures/hush-mac-edited-on-windows.kdbx");
        std::fs::copy(&f.path, target).unwrap();
    }
    let reopened = Session::open(&f.path, password).unwrap();
    let entry = reopened.db.entry(github).unwrap();
    assert_eq!(entry.get(fields::PASSWORD), Some("windows-password"));
    let history: Vec<&str> = entry.history.as_ref().unwrap().get_entries().iter().map(|v| v.get(fields::PASSWORD).unwrap()).collect();
    assert_eq!(history, vec!["mac-password-1", "mac-password-1", "mac-password-2"]);
    assert!(entry.custom_data.contains_key(model::HIDDEN_FROM_AGENTS_KEY), "se conserva al guardar");
    assert_eq!(entry.attachments().count(), 1, "el adjunto sigue ahí");
    assert!(entry.get("KPEX_PASSKEY_RELYING_PARTY").is_some(), "la clave de acceso sigue ahí");
}

/// Escribe el archivo que la prueba de Swift abre con KDBXKit (`WindowsCompatTests`).
/// Se ejecuta a mano: `HUSH_WRITE_FIXTURE=1 cargo test write_windows_fixture`.
#[test]
fn write_windows_fixture() {
    if std::env::var("HUSH_WRITE_FIXTURE").is_err() {
        return;
    }
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../Tests/BovedaCoreTests/Fixtures/hush-windows.kdbx");
    let _ = std::fs::remove_file(&path);
    let password = Credentials::new(Some("hush-fixture-password".into()), None);
    let mut session = Session::create(&path, "Windows", password).unwrap();
    let mut login = draft("Creada en Windows");
    login.otp = "JBSWY3DPEHPK3PXP".into();
    let id = edit::save_entry(&mut session.db, &login).unwrap();
    let mut change = draft("Creada en Windows");
    change.id = Some(id.uuid().to_string());
    change.otp = login.otp.clone();
    change.password = "segunda".into();
    edit::save_entry(&mut session.db, &change).unwrap();
    let mut card = draft("Tarjeta de Windows");
    card.kind = "card".into();
    card.fields = vec![EditableField { key: "Número de tarjeta".into(), value: "4111111111111111".into(), secret: true }];
    edit::save_entry(&mut session.db, &card).unwrap();
    let doomed = edit::save_entry(&mut session.db, &draft("Borrada")).unwrap();
    edit::delete_entry(&mut session.db, doomed).unwrap();
    session.save(&BackupStore::new(std::env::temp_dir().join("hush-fixture-backups"))).unwrap();
}

/// Con una base real de pruebas (la demo de TESTING.md): se abre, se guarda en otro sitio y el
/// contenido sigue siendo el mismo. Solo corre si se indica la base.
#[test]
fn demo_vault_round_trip() {
    let (Ok(path), Ok(password_file)) = (std::env::var("HUSH_DEMO_VAULT"), std::env::var("HUSH_DEMO_PASSWORD_FILE")) else {
        return;
    };
    let password = std::fs::read_to_string(password_file).unwrap().trim().to_string();
    let f = fixture();
    std::fs::copy(&path, &f.path).unwrap();
    let credentials = Credentials::new(Some(password), None);
    let original = keepass::Database::get_xml(&mut std::fs::File::open(&path).unwrap(), credentials.key().unwrap()).unwrap();
    let mut session = Session::open(&f.path, credentials.clone()).unwrap();
    let entries = session.db.num_entries();
    session.save(&f.backups).unwrap();
    let saved = keepass::Database::get_xml(&mut std::fs::File::open(&f.path).unwrap(), credentials.key().unwrap()).unwrap();
    let reopened = Session::open(&f.path, credentials).unwrap();
    assert_eq!(reopened.db.num_entries(), entries);
    assert_eq!(reopened.db, session.db);
    std::fs::write(f.path.with_extension("original.xml"), &original).unwrap();
    std::fs::write(f.path.with_extension("saved.xml"), &saved).unwrap();
    if let Ok(dir) = std::env::var("HUSH_DEMO_XML_OUT") {
        std::fs::write(Path::new(&dir).join("original.xml"), &original).unwrap();
        std::fs::write(Path::new(&dir).join("saved.xml"), &saved).unwrap();
    }
}

#[test]
fn local_audit_finds_weak_repeated_and_expired() {
    let f = fixture();
    let mut session = Session::create(&f.path, "Auditoría", creds()).unwrap();
    let mut weak = draft("Débil");
    weak.password = "1234".into();
    let weak = edit::save_entry(&mut session.db, &weak).unwrap();
    let a = edit::save_entry(&mut session.db, &draft("A")).unwrap();
    let b = edit::save_entry(&mut session.db, &draft("B")).unwrap();
    let mut old = draft("Caducada");
    old.password = "otra-clave-larga-y-unica-99".into();
    old.expires = Some("2020-01-01".into());
    let old = edit::save_entry(&mut session.db, &old).unwrap();
    let audit = model::audit(&session.db);
    assert_eq!(audit.weak, vec![weak.uuid().to_string()]);
    let mut dups = vec![a.uuid().to_string(), b.uuid().to_string()];
    dups.sort();
    assert_eq!(audit.duplicates, dups);
    assert_eq!(audit.expired, vec![old.uuid().to_string()]);
}
