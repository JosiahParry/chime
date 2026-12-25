//! Owners, cleanup and context.

use crate::node::Callback;
use extendr_api::{error::Result, prelude::*};
use reactive_graph::{
    graph::untrack,
    owner::{on_cleanup, provide_context, use_context, Owner, StoredValue},
    prelude::*,
};
use send_wrapper::SendWrapper;
use std::{
    collections::HashMap,
    sync::{Arc, LazyLock, Mutex},
};

/// Shells that wait for reuse. An owner keeps a reference to every child until
/// it ends, so a new child per page or per run of a slot would add up.
type Shells = Arc<Mutex<Vec<Owner>>>;

/// The parent of every other owner. A static never drops, so no R code runs
/// while R shuts down.
static ROOT: LazyLock<(Owner, Shells)> = LazyLock::new(|| (Owner::new(), Shells::default()));

/// An owner inside a shell. Cleaning the shell drops the owner, with its
/// contexts, and leaves the shell ready for the next scope.
#[derive(Clone)]
struct ScopeInner {
    owner: Owner,
    shell: Owner,
    /// Where the shell goes when the scope ends.
    home: Shells,
    /// Shells of the scopes opened in this one.
    shells: Shells,
}

/// A handle to a scope that its parent stores. R may collect the handle at any
/// time without ending the scope.
struct Scope(StoredValue<ScopeInner>);

impl Scope {
    fn new(parent: &Owner, home: &Shells) -> ExternalPtr<Self> {
        let free = with_shells(home, Vec::pop);
        let shell = free.unwrap_or_else(|| parent.with(Owner::new));
        let scope = shell.with(|| {
            StoredValue::new(ScopeInner {
                owner: Owner::new(),
                shell: shell.clone(),
                home: home.clone(),
                shells: Shells::default(),
            })
        });
        ExternalPtr::new(Self(scope))
    }

    fn inner(&self) -> Result<ScopeInner> {
        self.0
            .try_get_value()
            .ok_or_else(|| Error::Other("This owner was disposed of.".into()))
    }
}

fn with_shells<T>(shells: &Shells, edit: impl FnOnce(&mut Vec<Owner>) -> T) -> T {
    edit(&mut shells.lock().expect("shells"))
}

/// The crate looks contexts up by Rust type, so one map stores every R key.
#[derive(Clone, Default)]
struct Contexts(HashMap<String, SendWrapper<Robj>>);

// Make the root the owner of everything created outside another owner.
#[extendr]
fn root_enter() {
    ROOT.0.set();
}

// Report whether new values would belong to the root.
#[extendr]
fn is_at_root() -> bool {
    Owner::current().is_none_or(|owner| owner == ROOT.0)
}

// Create a scope in the root, whatever the current owner is.
#[extendr]
fn scope_create_top() -> ExternalPtr<Scope> {
    Scope::new(&ROOT.0, &ROOT.1)
}

// Make a scope the current owner until scope_leave().
#[extendr]
fn scope_enter(scope: ExternalPtr<Scope>) -> Result<()> {
    scope.inner()?.owner.set();
    Ok(())
}

// Create a scope in the current owner.
#[extendr]
fn scope_create() -> ExternalPtr<Scope> {
    match Owner::current() {
        Some(owner) if owner != ROOT.0 => Scope::new(&owner, &Shells::default()),
        _ => Scope::new(&ROOT.0, &ROOT.1),
    }
}

// Create a scope in another one. Use this for scopes that come and go while
// their parent stays.
#[extendr]
fn scope_open(parent: ExternalPtr<Scope>) -> Result<ExternalPtr<Scope>> {
    let parent = parent.inner()?;
    Ok(Scope::new(&parent.owner, &parent.shells))
}

#[extendr]
fn scope_run(scope: ExternalPtr<Scope>, run: Function) -> Result<Robj> {
    scope.inner()?.owner.with(|| run.call(pairlist!()))
}

#[extendr]
fn scope_dispose(scope: ExternalPtr<Scope>) {
    if let Ok(ScopeInner { shell, home, .. }) = scope.inner() {
        shell.cleanup();
        with_shells(&home, |shells| shells.push(shell));
    }
}

#[extendr]
fn untrack_run(run: Function) -> Result<Robj> {
    untrack(|| run.call(pairlist!()))
}

#[extendr]
fn cleanup_add(run: Function) {
    let run = Callback::new(run);
    on_cleanup(move || {
        // The R function reports its own errors.
        run.call().ok();
    });
}

#[extendr]
fn context_provide(key: String, value: Robj) {
    let mut contexts = use_context::<Contexts>().unwrap_or_default();
    contexts.0.insert(key, SendWrapper::new(value));
    provide_context(contexts);
}

#[extendr]
fn context_use(key: &str) -> Robj {
    use_context::<Contexts>()
        .and_then(|contexts| contexts.0.get(key).cloned())
        .map_or_else(Robj::null, SendWrapper::take)
}

extendr_module! {
    mod scope;
    fn root_enter;
    fn is_at_root;
    fn scope_create_top;
    fn scope_enter;
    fn scope_create;
    fn scope_open;
    fn scope_run;
    fn scope_dispose;
    fn untrack_run;
    fn cleanup_add;
    fn context_provide;
    fn context_use;
}
