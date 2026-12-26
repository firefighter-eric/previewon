#include "previewon.h"
#include <assert.h>
#include <stddef.h>

int main(void) {
    POSource sources[] = {{1,4}, {2,1}};
    POSession *s = NULL;
    assert(po_abi_version() == 1 && po_max_pages() >= 1000);
    assert(po_create(NULL, 1, 0, &s) == PO_NULL && !s);
    assert(po_create(sources, 2, 0, &s) == PO_OK && s);
    POState state;
    assert(po_state(s,&state) == PO_OK && state.count == 5 && !state.dirty);
    assert(po_edit(s,PO_RIGHT,2,0) == 2);
    assert(po_edit(s,PO_MOVE,2,0) == 0);
    assert(po_edit(s,PO_MOVE,0,5) == PO_INDEX);
    POPage pages[5];
    assert(po_copy_pages(s,pages,4) == PO_LIMIT);
    assert(po_copy_pages(s,pages,5) == PO_OK);
    assert(pages[0].id == 3 && pages[0].turns == 1 && pages[4].source == 2);
    assert(pages[4].crop.width == 1 && pages[4].crop.height == 1);
    PORect highlight = {0.25,0.125,0.5,0.25}, output;
    assert(po_highlight(s,0,&highlight,1) == 0);
    assert(po_copy_highlights(s,0,&output,1) == PO_OK && output.y == 0.125);
    assert(po_state(s,&state) == PO_OK && state.dirty && state.can_undo);
    assert(po_mark_saved(s,state.revision) == PO_OK);
    assert(po_edit(s,PO_UNDO,0,0) == 0);
    assert(po_mark_saved(s,state.revision) == PO_STALE);
    POPageRef refs[] = {{1,0}, {2,0}, {1,0}, {1,0}};
    POReuse pairs[2];
    assert(po_review_pages(refs, 4, NULL, 0) == 2);
    assert(po_review_pages(refs, 4, pairs, 1) == PO_LIMIT);
    assert(po_review_pages(refs, 4, pairs, 2) == 2);
    assert(pairs[0].first == 0 && pairs[0].again == 2);
    assert(pairs[1].first == 0 && pairs[1].again == 3);
    const uint32_t selected[] = {0,2,4};
    assert(po_edit_pages(s, PO_RIGHT, selected, 3, 0) == 0);
    assert(po_copy_pages(s,pages,5) == PO_OK && pages[0].turns == 2 && pages[4].turns == 1);
    assert(po_edit(s, PO_UNDO, 0, 0) == 0);
    uint8_t text[] = "test";
    POMark mark = {.bounds=highlight, .weight=2, .size=18, .kind=PO_NOTE, .text_count=4, .text=text};
    assert(po_splice_marks(s,1,0,0,&mark,1)==1);
    text[0]='x';
    POMark got;
    assert(po_get_mark(s,1,0,&got)==0 && got.text_count==4 && got.text[0]=='t');
    assert(po_get_mark(s,1,1,&got)==PO_INDEX);
    assert(po_get_mark(s,1,0,NULL)==PO_NULL);
    mark.text=NULL;
    assert(po_splice_marks(s,1,0,1,&mark,1)==PO_NULL);
    POStyle style;
    assert(po_page_style(s,1,&style)==1 && !style.bookmarked);
    style.bookmarked=1;
    assert(po_set_style(s,1,&style)==1);
    assert(po_copy_pages(s,pages,5)==0 && pages[1].layer_version>0);
    assert(po_edit(s,PO_UNDO,0,0)==1);
    assert(po_page_style(s,1,&style)==1 && !style.bookmarked);
    po_destroy(s);
    po_destroy(NULL);
    return 0;
}
