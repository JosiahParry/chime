//! Signals and memos over R values.

use extendr_api::{error::Result, prelude::*};
use reactive_graph::{computed::ArcMemo, graph::ReactiveNode, prelude::*};
use reactive_graph::{computed::Memo, signal::RwSignal};
use send_wrapper::SendWrapper;

/// An R value in the graph. `SendWrapper` meets the crate's `Send` bounds,
/// because the graph only ever runs on R's thread.
#[derive(Clone)]
pub struct Value(SendWrapper<Robj>);

impl Value {
    fn new(value: Robj) -> Self {
        Self(SendWrapper::new(value))
    }

    pub fn into_robj(self) -> Robj {
        self.0.take()
    }
}

/// Two values are equal when R's `identical()` says so.
impl PartialEq for Value {
    fn eq(&self, other: &Self) -> bool {
        *self.0 == *other.0
    }
}

/// An R function the graph calls without arguments.
pub struct Callback(SendWrapper<Function>);

impl Callback {
    pub fn new(function: Function) -> Self {
        Self(SendWrapper::new(function))
    }

    pub fn call(&self) -> Result<Robj> {
        self.0.call(pairlist!())
    }
}

/// `None` when an interrupt or a full stack stopped the function.
type Computed = Option<Value>;

struct SignalNode(RwSignal<Value>);
struct MemoNode(Memo<Computed>);

const DISPOSED: &str = "This value was disposed of with the owner that created it.";

fn disposed() -> Error {
    Error::Other(DISPOSED.into())
}

#[extendr]
fn signal_create(value: Robj) -> ExternalPtr<SignalNode> {
    ExternalPtr::new(SignalNode(RwSignal::new(Value::new(value))))
}

#[extendr]
fn signal_read(node: ExternalPtr<SignalNode>) -> Result<Robj> {
    node.0.try_get().map(Value::into_robj).ok_or_else(disposed)
}

#[extendr]
fn signal_peek(node: ExternalPtr<SignalNode>) -> Result<Robj> {
    let value = node.0.try_get_untracked();
    value.map(Value::into_robj).ok_or_else(disposed)
}

#[extendr]
fn signal_write(node: ExternalPtr<SignalNode>, value: Robj) -> Result<()> {
    match node.0.try_set(Value::new(value)) {
        None => Ok(()),
        Some(_) => Err(disposed()),
    }
}

#[extendr]
fn signal_dispose(node: ExternalPtr<SignalNode>) {
    node.0.dispose();
}

// `equal` replaces `identical()`. It receives the old and the new value.
#[extendr]
fn memo_create(compute: Function, equal: Option<Function>) -> ExternalPtr<MemoNode> {
    let compute = Callback::new(compute);
    let equal = equal.map(SendWrapper::new);
    let memo = Memo::new_owning(move |previous: Option<Computed>| {
        let value = compute.call().ok().map(Value::new);
        let same = match (previous.flatten(), &value, &equal) {
            (Some(old), Some(new), None) => old == *new,
            (Some(old), Some(new), Some(equal)) => equal
                .call(pairlist!(old.into_robj(), new.clone().into_robj()))
                .is_ok_and(|same| bool::try_from(same).unwrap_or(false)),
            _ => false,
        };
        (value, !same)
    });
    ExternalPtr::new(MemoNode(memo))
}

fn computed(node: &MemoNode, value: Option<Computed>) -> Result<Robj> {
    match value {
        Some(Some(value)) => Ok(value.into_robj()),
        Some(None) => {
            // Compute again on the next read.
            ArcMemo::from(node.0).mark_dirty();
            Err(Error::Other(
                "R stopped while it computed this value.".into(),
            ))
        }
        None => Err(disposed()),
    }
}

#[extendr]
fn memo_read(node: ExternalPtr<MemoNode>) -> Result<Robj> {
    computed(&node, node.0.try_get())
}

#[extendr]
fn memo_peek(node: ExternalPtr<MemoNode>) -> Result<Robj> {
    computed(&node, node.0.try_get_untracked())
}

#[extendr]
fn memo_dispose(node: ExternalPtr<MemoNode>) {
    node.0.dispose();
}

extendr_module! {
    mod node;
    fn signal_create;
    fn signal_read;
    fn signal_peek;
    fn signal_write;
    fn signal_dispose;
    fn memo_create;
    fn memo_read;
    fn memo_peek;
    fn memo_dispose;
}
