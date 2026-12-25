//! R bindings for the `reactive_graph` crate.

use extendr_api::prelude::*;

mod effect;
mod node;
mod scope;

extendr_module! {
    mod chime;
    use effect;
    use node;
    use scope;
}
