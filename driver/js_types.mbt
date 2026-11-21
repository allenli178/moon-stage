///|
/// Opaque handles to JS objects, backed by JS references on the js and
/// wasm-gc backends. All browser access goes through the `extern "js"`
/// functions in this package; nothing else in moon-stage may touch these.
pub type HtmlCanvasElement

///|
/// A DOM `Element` — the parameter type of the HTML-in-Canvas drawing APIs
/// (elements must be `drawable` canvas descendants).
pub type Element

///|
/// A 2D canvas rendering context (`CanvasRenderingContext2D`).
pub type CanvasRenderingContext2D

///|
/// Handle for a live `ResizeObserver` registration, so callers can stop
/// observing.
pub type ResizeObserverHandle

///|
/// An `ElementImage`: a transferable reference to the most recent snapshot
/// of a `drawable` element (see `capture_element_image`).
pub type ElementImage

///|
/// The global `document` object.
pub type Document
