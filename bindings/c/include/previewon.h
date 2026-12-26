#ifndef PREVIEWON_H
#define PREVIEWON_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

// v1. Handles are owned by the caller and accessed serially. The library
// retains no caller pointers. All indices are zero-based. Errors are negative.
typedef struct POSession POSession;
typedef struct { uint32_t first, again; } POReuse;
typedef struct { uint64_t source; uint32_t offset; } POPageRef;
typedef struct { uint64_t id; uint32_t count; } POSource;
typedef struct { double x, y, width, height; } PORect;
typedef struct {
    uint64_t id, source;
    uint32_t offset, turns, highlight_count, layer_version;
    PORect crop;
} POPage;
typedef struct { double x, y; } POPoint;
typedef struct {
    double exposure, brightness, contrast, saturation, warmth, sharpness;
    uint8_t flip_x, flip_y, bookmarked, background;
} POStyle;
enum {
    PO_HIGHLIGHT = 1, PO_UNDERLINE, PO_STRIKEOUT, PO_RECTANGLE, PO_ELLIPSE,
    PO_LINE, PO_ARROW, PO_INK, PO_TEXT, PO_NOTE, PO_SIGNATURE, PO_STAR, PO_POLYGON
};
// Each additional stroke in a multi-stroke signature carries this trait.
// Splice complete signatures only. All strokes share bounds and appearance.
enum { PO_SIGNATURE_CONTINUATION = 1u << 4 };
typedef struct {
    PORect bounds;
    double weight, size;
    uint32_t kind, color, text_count, point_count;
    const uint8_t *text;
    const POPoint *points;
    uint32_t fill, traits;
} POMark;
typedef struct {
    uint64_t revision;
    uint32_t count;
    uint8_t dirty, read_only, can_undo, can_redo;
} POState;

enum {
    PO_OK = 0, PO_NULL = -1, PO_EMPTY = -2, PO_SOURCE = -3, PO_LIMIT = -4,
    PO_INDEX = -5, PO_LAST = -6, PO_HISTORY = -7, PO_RECT = -8,
    PO_READ_ONLY = -9, PO_INVALID = -10, PO_STALE = -11, PO_INTERNAL = -99
};
enum {
    PO_MOVE = 1, PO_REMOVE = 2, PO_DUPLICATE = 3, PO_LEFT = 4,
    PO_RIGHT = 5, PO_CLEAR_MARKS = 6, PO_UNDO = 7, PO_REDO = 8
};

uint32_t po_abi_version(void);
uint32_t po_max_pages(void);
int32_t po_create(const POSource *sources, uint32_t count, uint8_t read_only, POSession **out);
// A single form source accepts field edits only, with ordinary undo/redo.
int32_t po_create_form(const POSource *source, POSession **out);
typedef struct { uint32_t key, length; const uint8_t *text; } POField;
// NULL,0 restores the initial value. A non-NULL empty string clears a field.
int32_t po_set_field(POSession *session, uint32_t index, uint32_t key, const uint8_t *bytes, uint32_t length);
// Returned UTF-8 strings are borrowed until the next session mutation.
int32_t po_fields(const POSession *session, uint32_t index, POField *out, uint32_t capacity);
void po_destroy(POSession *session);
int32_t po_state(const POSession *session, POState *out);
int32_t po_copy_pages(const POSession *session, POPage *out, uint32_t capacity);
int32_t po_copy_highlights(const POSession *session, uint32_t index, PORect *out, uint32_t capacity);
// Read style and return the number of marks, or a negative error.
int32_t po_page_style(const POSession *session, uint32_t index, POStyle *out);
// The returned UTF-8 and point buffers are borrowed, read-only and valid until
// the next mutating call or destruction. Copy them before editing the session.
int32_t po_get_mark(const POSession *session, uint32_t index, uint32_t mark, POMark *out);
int32_t po_set_style(POSession *session, uint32_t index, const POStyle *style);
// In-place straight-alpha sRGB, tightly packed 4*width*height bytes.
// Returns number of newly cleared background pixels or a negative error.
int32_t po_adjust_rgba(uint8_t *pixels, uint32_t length, uint32_t width, uint32_t height, const POStyle *style);
// Replace [first, first+remove) with count marks. Copies all caller buffers.
int32_t po_splice_marks(POSession *session, uint32_t index, uint32_t first, uint32_t remove, const POMark *marks, uint32_t count);
int32_t po_retains_source(const POSession *session, uint64_t id);
// Analyze an immutable page list. Give identical inputs a shared positive
// source key. Returns pair count. NULL/0 for out/capacity is a size query.
int32_t po_review_pages(const POPageRef *pages, uint32_t count, POReuse *out, uint32_t capacity);
int32_t po_mark_saved(POSession *session, uint64_t revision);
// Successful editing calls return the page index to focus, not a status flag.
int32_t po_edit(POSession *session, uint32_t action, uint32_t index, uint32_t destination);
// Strictly increasing distinct positions. For moves, destination is the final
// position of the first page in the group. One undo restores the entire set.
int32_t po_edit_pages(POSession *session, uint32_t action, const uint32_t *indices, uint32_t count, uint32_t destination);
int32_t po_insert(POSession *session, uint32_t index, const POSource *sources, uint32_t count);
int32_t po_crop(POSession *session, uint32_t index, PORect rect);
int32_t po_highlight(POSession *session, uint32_t index, const PORect *rects, uint32_t count);
int32_t po_map_selection(PORect bounds, PORect selection, uint32_t turns, PORect *out);

#ifdef __cplusplus
}
#endif
#endif
