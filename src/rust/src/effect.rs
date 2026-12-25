//! Effects that wait until a batch ends, then run in creation order.
//!
//! The crate offers two effects. `Effect` needs an async executor, and
//! `ImmediateEffect` runs while a write is still marking the graph, so it can
//! see one source updated and another stale.

use crate::node::Callback;
use extendr_api::{error::Result, prelude::*};
use indexmap::IndexSet;
use reactive_graph::graph::{
    AnySource, AnySubscriber, ReactiveNode, ReactiveNodeState, Source, Subscriber, ToAnySubscriber,
    WithObserver,
};
use reactive_graph::owner::{on_cleanup, Owner};
use std::{
    cell::{Cell, RefCell},
    collections::BTreeMap,
    sync::{Arc, Mutex, Weak},
};

/// How often one effect may run in a flush before chime calls it a cycle.
const MAX_RUNS: u32 = 100;

thread_local! {
    static NEXT_ID: Cell<u64> = const { Cell::new(0) };
    static QUEUE: RefCell<BTreeMap<u64, Weak<EffectInner>>> = const { RefCell::new(BTreeMap::new()) };
    static BATCHES: Cell<u32> = const { Cell::new(0) };
    static FLUSH: Cell<u64> = const { Cell::new(0) };
    static FLUSHING: Cell<bool> = const { Cell::new(false) };
}

struct State {
    node: ReactiveNodeState,
    sources: IndexSet<AnySource>,
    disposed: bool,
    flush: u64,
    runs: u32,
}

struct EffectInner {
    id: u64,
    this: Weak<EffectInner>,
    owner: Owner,
    callback: Callback,
    report_cycle: Callback,
    state: Mutex<State>,
}

struct EffectNode(Weak<EffectInner>);

impl EffectInner {
    fn new(callback: Callback, report_cycle: Callback) -> Arc<Self> {
        let id = NEXT_ID.get();
        NEXT_ID.set(id + 1);
        Arc::new_cyclic(|this| Self {
            id,
            this: this.clone(),
            owner: Owner::new(),
            callback,
            report_cycle,
            state: Mutex::new(State {
                node: ReactiveNodeState::Dirty,
                sources: IndexSet::new(),
                disposed: false,
                flush: 0,
                runs: 0,
            }),
        })
    }

    /// Edit the state. No R code runs while the lock is held.
    fn with_state<T>(&self, edit: impl FnOnce(&mut State) -> T) -> T {
        edit(&mut self.state.lock().expect("effect state"))
    }

    fn mark(&self, node: ReactiveNodeState) {
        let queue = self.with_state(|state| {
            state.node = state.node.max(node);
            !state.disposed
        });
        if queue {
            QUEUE.with_borrow_mut(|queue| queue.insert(self.id, self.this.clone()));
        }
    }

    fn needs_run(&self) -> bool {
        let (node, sources) = self.with_state(|state| {
            let sources = match state.node {
                ReactiveNodeState::Check => state.sources.clone(),
                _ => IndexSet::new(),
            };
            (state.node, sources)
        });
        let changed = match node {
            ReactiveNodeState::Clean => false,
            ReactiveNodeState::Dirty => true,
            ReactiveNodeState::Check => self
                .to_any_subscriber()
                .with_observer(|| sources.iter().any(|source| source.update_if_necessary())),
        };
        if !changed {
            self.with_state(|state| state.node = ReactiveNodeState::Clean);
        }
        changed
    }

    fn run(&self) -> Result<Robj> {
        let this = self.to_any_subscriber();
        let before = self.with_state(|state| state.sources.clone());
        self.clear_sources(&this);
        self.with_state(|state| state.node = ReactiveNodeState::Clean);
        let value = self
            .owner
            .with_cleanup(|| this.with_observer(|| self.callback.call()));
        if value.is_err() {
            self.follow_again(before);
        }
        value
    }

    /// An interrupt can stop a run before it reads its sources. Follow the old
    /// ones, so that the next change runs the effect again.
    fn follow_again(&self, sources: IndexSet<AnySource>) {
        if self.with_state(|state| state.disposed) {
            return;
        }
        for source in sources {
            source.add_subscriber(self.to_any_subscriber());
            self.add_source(source);
        }
        self.with_state(|state| state.node = ReactiveNodeState::Dirty);
    }

    /// Skip a run that is one too many. R hears about it once per flush.
    fn stop_cycle(&self, runs: u32) -> Result<Robj> {
        self.with_state(|state| state.node = ReactiveNodeState::Clean);
        if runs > MAX_RUNS + 1 {
            return Ok(Robj::null());
        }
        self.owner.with(|| self.report_cycle.call())
    }

    /// Count the runs in the current flush, with this one.
    fn count_run(&self) -> u32 {
        self.with_state(|state| {
            if state.flush != FLUSH.get() {
                state.flush = FLUSH.get();
                state.runs = 0;
            }
            state.runs += 1;
            state.runs
        })
    }

    fn dispose(&self) {
        self.with_state(|state| state.disposed = true);
        self.clear_sources(&self.to_any_subscriber());
        self.owner.cleanup();
    }
}

impl ToAnySubscriber for EffectInner {
    fn to_any_subscriber(&self) -> AnySubscriber {
        AnySubscriber(self.this.as_ptr() as usize, self.this.clone())
    }
}

impl ReactiveNode for EffectInner {
    fn mark_dirty(&self) {
        self.mark(ReactiveNodeState::Dirty);
    }

    fn mark_check(&self) {
        self.mark(ReactiveNodeState::Check);
    }

    fn mark_subscribers_check(&self) {}

    fn update_if_necessary(&self) -> bool {
        false
    }
}

impl Subscriber for EffectInner {
    fn add_source(&self, source: AnySource) {
        self.with_state(|state| state.sources.insert(source));
    }

    fn clear_sources(&self, subscriber: &AnySubscriber) {
        let sources = self.with_state(|state| std::mem::take(&mut state.sources));
        for source in sources {
            source.remove_subscriber(subscriber);
        }
    }
}

// The current owner keeps the effect alive. `report_cycle` returns what `run`
// would: `NULL`, or a failure.
#[extendr]
fn effect_create(run: Function, report_cycle: Function) -> ExternalPtr<EffectNode> {
    let effect = EffectInner::new(Callback::new(run), Callback::new(report_cycle));
    let node = EffectNode(Arc::downgrade(&effect));
    on_cleanup(move || effect.dispose());
    ExternalPtr::new(node)
}

// Returns what the R function returned: `NULL`, or the failure it caught.
#[extendr]
fn effect_run(node: ExternalPtr<EffectNode>) -> Result<Robj> {
    node.0
        .upgrade()
        .map_or(Ok(Robj::null()), |effect| effect.run())
}

#[extendr]
fn effect_dispose(node: ExternalPtr<EffectNode>) {
    if let Some(effect) = node.0.upgrade() {
        effect.dispose();
    }
}

// Hold effects back until `run` returns.
#[extendr]
fn batch_run(run: Function) -> Result<Robj> {
    BATCHES.set(BATCHES.get() + 1);
    let value = run.call(pairlist!());
    BATCHES.set(BATCHES.get() - 1);
    value
}

fn next_effect() -> Option<Arc<EffectInner>> {
    while let Some((_, effect)) = QUEUE.with_borrow_mut(BTreeMap::pop_first) {
        if let Some(effect) = effect.upgrade() {
            return Some(effect);
        }
    }
    None
}

fn drain() -> Result<Robj> {
    let mut failure = Robj::null();
    while let Some(effect) = next_effect() {
        if !effect.needs_run() {
            continue;
        }
        let runs = effect.count_run();
        let result = if runs > MAX_RUNS {
            effect.stop_cycle(runs)?
        } else {
            effect.run()?
        };
        if failure.is_null() {
            failure = result;
        }
    }
    Ok(failure)
}

// Run every waiting effect, unless a batch or a flush is already open.
// Returns the first failure.
#[extendr]
fn flush_effects() -> Result<Robj> {
    if BATCHES.get() > 0 || FLUSHING.get() {
        return Ok(Robj::null());
    }
    FLUSHING.set(true);
    FLUSH.set(FLUSH.get() + 1);
    let failure = drain();
    FLUSHING.set(false);
    failure
}

#[extendr]
fn is_settled() -> bool {
    BATCHES.get() == 0 && !FLUSHING.get()
}

extendr_module! {
    mod effect;
    fn effect_create;
    fn effect_run;
    fn effect_dispose;
    fn batch_run;
    fn flush_effects;
    fn is_settled;
}
