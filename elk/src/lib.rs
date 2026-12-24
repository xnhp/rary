//! The Emacs module `rary-elk-core`: ELK layouts for `rary-elk.el`, by the Rust port
//! of the Eclipse Layout Kernel (crate `elk-layout`). The graph goes in and out as the
//! ELK JSON graph of elkjs. A module of its own, so `rary-core` builds and links
//! without `elk-layout`. It keeps no state: a reload of a copy just redefines the
//! functions.

use emacs::{defun, Env, Error, IntoLisp, Result, Value};

emacs::plugin_is_GPL_compatible!();

#[emacs::module(name = "rary-elk-core")]
fn init(_: &Env) -> Result<()> {
    Ok(())
}

/// The laid-out graph of the ELK JSON graph GRAPH, as a JSON string.
/// The algorithm and its options are the `layoutOptions` of GRAPH.
fn layout_graph(graph: &str) -> std::result::Result<String, String> {
    elk_layout::layout_json(graph, "{}")
}

/// The IDs of the registered ELK algorithms, in the order of ELK.
fn algorithm_ids() -> std::result::Result<Vec<String>, String> {
    let json = elk_layout::known_layout_algorithms()?;
    let list: Vec<serde_json::Value> = serde_json::from_str(&json).map_err(|e| e.to_string())?;
    Ok(list.iter().filter_map(|a| a["id"].as_str().map(str::to_owned)).collect())
}

/// Lay out GRAPH, an ELK JSON graph as a string, and return the laid-out graph as a
/// JSON string. The algorithm and its options are the `layoutOptions` of GRAPH.
#[defun]
fn layout(graph: String) -> Result<String> {
    layout_graph(&graph).map_err(|e| Error::msg(format!("ELK layout failed: {e}")))
}

/// The IDs of the ELK algorithms, a list of strings such as "org.eclipse.elk.layered".
#[defun]
fn algorithms(env: &Env) -> Result<Value<'_>> {
    let ids = algorithm_ids().map_err(|e| Error::msg(format!("ELK algorithms: {e}")))?;
    let ids = ids.into_iter().map(|a| a.into_lisp(env)).collect::<Result<Vec<_>>>()?;
    env.list(&ids)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spore_overlap_moves_overlapping_cards_apart() {
        let graph = r#"{"id": "root",
            "layoutOptions": {"elk.algorithm": "org.eclipse.elk.sporeOverlap", "elk.spacing.nodeNode": 10},
            "children": [{"id": "a", "x": 0, "y": 0, "width": 200, "height": 100},
                         {"id": "b", "x": 50, "y": 20, "width": 200, "height": 100}],
            "edges": []}"#;
        let out: serde_json::Value = serde_json::from_str(&layout_graph(graph).unwrap()).unwrap();
        let pos = |i: usize| {
            let c = &out["children"][i];
            (c["x"].as_f64().unwrap(), c["y"].as_f64().unwrap())
        };
        let ((ax, ay), (bx, by)) = (pos(0), pos(1));
        assert!((bx - ax).abs() >= 200.0 || (by - ay).abs() >= 100.0, "{out}");
    }

    #[test]
    fn unknown_algorithm_is_an_error() {
        let graph = r#"{"id": "root", "layoutOptions": {"elk.algorithm": "no.such.algorithm"},
            "children": [{"id": "a", "width": 10, "height": 10}]}"#;
        assert!(layout_graph(graph).is_err());
    }

    #[test]
    fn algorithms_include_spore_and_layered() {
        let ids = algorithm_ids().unwrap();
        assert!(ids.iter().any(|a| a == "org.eclipse.elk.sporeOverlap"), "{ids:?}");
        assert!(ids.iter().any(|a| a == "org.eclipse.elk.layered"), "{ids:?}");
    }
}
