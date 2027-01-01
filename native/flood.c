/* The fast lane for a program printing faster than anyone reads. It understands
 * printable text, SGR, tabs, CR LF and erase-to-end-of-line, and writes whole rows
 * in the compact history format of src/kiwi/terminal/history_codec.lua: those that
 * only scroll past straight into history, the last screenful onto a sheet that Lua
 * puts on the screen. Anything else stops it, and Lua goes on.
 * Lua also decides what every style, character width and joined character means;
 * this file only remembers the answers. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { KIWI_FLOOD_STYLES = 4096, KIWI_FLOOD_SLOTS = 16384, KIWI_FLOOD_SEQUENCE = 48 };
enum { KIWI_FLOOD_SPANS = 2048, KIWI_FLOOD_SPAN = 48, KIWI_FLOOD_TOKENS = 120 };
/* What Lua is asked: what a sequence, a character or a few joined ones mean. */
enum { KIWI_FLOOD_DONE, KIWI_FLOOD_FULL, KIWI_FLOOD_STYLE, KIWI_FLOOD_WIDTH, KIWI_FLOOD_SPAN_MEANING };
/* What Lua says of a character. An open one may join whatever comes next. */
enum { UNKNOWN, NARROW, WIDE, REFUSED, EXTENDS, EXTENDS_OPEN, STARTS_OPEN };
enum { WRAPPED = 1, REGIONS = 4, REVISION = 16, ASCII = 32 };

typedef struct { uint32_t offset, line_id; uint16_t columns, flags; } kiwi_history_row;
typedef struct { uint8_t bytes[KIWI_FLOOD_SEQUENCE]; uint16_t length, from, to, used; } transition;
/* A character and those that join it, perhaps several such, as history stores them. */
typedef struct {
  uint8_t bytes[KIWI_FLOOD_SPAN], tokens[KIWI_FLOOD_TOKENS];
  uint16_t length, size, columns, revision; /* `size` of the tokens; no columns: not for this lane */
  uint8_t used, first, solid, last, last_size; /* columns of the first codepoint; whether that never changed; the last codepoint */
} span;
typedef struct { uint32_t at, last_at, last_size, printed, steps; int32_t style; } row_start;
typedef struct { uint16_t to, length; } step; /* a sequence the scan understood */
typedef struct { /* kiwi_history_style */
  int32_t fg, bg, underline_color; uint32_t hyperlink;
  uint16_t fg_slot, bg_slot, underline_slot, flags;
  uint8_t underline_style, present;
} history_style;

typedef struct {
  /* set by Lua */
  const uint8_t *bytes;
  uint32_t length, at;          /* the end of the output, and where to start */
  int32_t columns, rows, style; /* the style at `at` */
  const uint8_t *tabs;          /* one byte per column */
  uint8_t *widths;              /* per codepoint: what Lua says of it, see above */
  uint32_t region;              /* the open command, or 0 */
  /* the chunk being filled */
  kiwi_history_row *index;
  uint8_t *body;
  history_style *styles;        /* NULL for the sheet, whose rows name styles as this file does */
  uint32_t style_count;
  uint32_t used, chunk_rows, rows_per_chunk, chunk_bytes;
  uint32_t finish;              /* where to stop writing: `show` or `keep` */
  uint32_t line_id;             /* of the next row */
  /* what Lua is asked for or told */
  uint32_t codepoint, sequence, sequence_length, attached, wrapped, widest;
  uint32_t starts, stop;        /* rows begun, and where the lane ends */
  uint32_t show, keep;          /* where the last screenful starts, and its last row, where Lua goes on */
  int32_t keep_style, column;   /* `column`: where the scan goes on after a question */
  uint32_t last_at, last_size;  /* the last character before `keep`, for a repeat (REP) after blank lines */
  uint32_t passed;              /* rows before `show` with something printed in them */
  /* private */
  uint32_t open, spanned, printed, row_printed;
  int32_t *known;               /* style in this chunk, by style; -1 unknown. 0 is a cell nobody wrote */
  int32_t *alias;               /* the first style that looks the same */
  history_style *catalog;
  transition *slots;
  span *spans;
  step *steps;
  uint32_t step_count, step_at, step_room;
  row_start *ring;
  int32_t ring_rows;
  uint8_t *text, *runs;
  uint32_t scratch;
} KiwiFlood;

KiwiFlood *kiwi_flood_new(void) {
  KiwiFlood *f = calloc(1, sizeof(*f));
  if (!f) return NULL;
  f->known = malloc(KIWI_FLOOD_STYLES * sizeof(int32_t));
  f->alias = calloc(KIWI_FLOOD_STYLES, sizeof(int32_t));
  f->catalog = calloc(KIWI_FLOOD_STYLES, sizeof(history_style));
  f->slots = calloc(KIWI_FLOOD_SLOTS, sizeof(transition));
  if (f->known && f->alias && f->catalog && f->slots) return f;
  free(f->known); free(f->alias); free(f->catalog); free(f->slots); free(f);
  return NULL;
}

void kiwi_flood_free(KiwiFlood *f) {
  if (!f) return;
  free(f->known); free(f->alias); free(f->catalog); free(f->slots); free(f->spans); free(f->steps);
  free(f->ring); free(f->text); free(f->runs); free(f);
}

void kiwi_flood_forget_styles(KiwiFlood *f) { memset(f->slots, 0, KIWI_FLOOD_SLOTS * sizeof(transition)); }
void kiwi_flood_new_chunk(KiwiFlood *f) { memset(f->known, 0xff, KIWI_FLOOD_STYLES * sizeof(int32_t)); }
/* How history stores a style, for Lua to fill in, and the first one that looks the same. */
history_style *kiwi_flood_style(KiwiFlood *f, int32_t style, int32_t alias) { f->alias[style] = alias; return &f->catalog[style]; }

/* Sequences and joined characters are 2 to 48 bytes: read them in words that may overlap. */
static inline uint64_t word8(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static inline uint32_t word4(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static inline uint32_t hash(const uint8_t *bytes, uint32_t length, uint32_t seed) {
  const uint64_t prime = 0x9e3779b97f4a7c15u;
  uint64_t value = ((uint64_t)seed << 32 | length) * prime;
  if (length >= 8) {
    for (uint32_t i = 0; i + 8 < length; i += 8) { value = (value ^ word8(bytes + i)) * prime; value ^= value >> 32; }
    value = (value ^ word8(bytes + length - 8)) * prime;
  } else if (length >= 4) value = (value ^ ((uint64_t)word4(bytes) << 32 | word4(bytes + length - 4))) * prime;
  else value = (value ^ ((uint64_t)bytes[0] << 16 | (uint64_t)bytes[length / 2] << 8 | bytes[length - 1])) * prime;
  return (uint32_t)(value >> 40);
}
static inline int same(const uint8_t *a, const uint8_t *b, uint32_t length) {
  if (length >= 8) {
    for (uint32_t i = 0; i + 8 < length; i += 8) if (word8(a + i) != word8(b + i)) return 0;
    return word8(a + length - 8) == word8(b + length - 8);
  }
  if (length >= 4) return word4(a) == word4(b) && word4(a + length - 4) == word4(b + length - 4);
  return a[0] == b[0] && a[length / 2] == b[length / 2] && a[length - 1] == b[length - 1];
}

static inline transition *find(KiwiFlood *f, int32_t from, const uint8_t *bytes, uint32_t length) {
  uint32_t start = hash(bytes, length, (uint32_t)from);
  for (uint32_t probe = 0; probe < 32; ++probe) {
    transition *slot = &f->slots[(start + probe) & (KIWI_FLOOD_SLOTS - 1)];
    if (!slot->used || (slot->from == from && slot->length == length && same(slot->bytes, bytes, length))) return slot;
  }
  return NULL;
}

/* Remember where the sequence last asked about leads. 0 when there is no room. */
int kiwi_flood_learn(KiwiFlood *f, int32_t from, int32_t to) {
  transition *slot = find(f, from, f->bytes + f->sequence, f->sequence_length);
  if (!slot || to < 0 || to >= KIWI_FLOOD_STYLES) return 0;
  memcpy(slot->bytes, f->bytes + f->sequence, f->sequence_length);
  slot->length = (uint16_t)f->sequence_length; slot->from = (uint16_t)from; slot->to = (uint16_t)to; slot->used = 1;
  return 1;
}

static inline span *find_span(KiwiFlood *f, const uint8_t *bytes, uint32_t length) {
  uint32_t start = hash(bytes, length, 0);
  for (uint32_t probe = 0; probe < 32; ++probe) {
    span *slot = &f->spans[(start + probe) & (KIWI_FLOOD_SPANS - 1)];
    if (!slot->used || (slot->length == length && same(slot->bytes, bytes, length))) return slot;
  }
  return NULL;
}

void kiwi_flood_forget_spans(KiwiFlood *f) { if (f->spans) memset(f->spans, 0, KIWI_FLOOD_SPANS * sizeof(span)); }

/* Remember what the joined characters last asked about come to. 0 when there is no room. */
int kiwi_flood_learn_span(KiwiFlood *f, uint32_t columns, uint32_t revision, uint32_t first, int solid, const uint8_t *tokens, uint32_t size) {
  const uint8_t *bytes = f->bytes + f->sequence;
  uint32_t length = f->sequence_length, last = length - 1;
  span *slot = find_span(f, bytes, length);
  if (!slot) return 0;
  if (size > KIWI_FLOOD_TOKENS) columns = size = 0;
  while (last > 0 && (bytes[last] & 0xc0) == 0x80) --last;
  memcpy(slot->bytes, bytes, length);
  if (size) memcpy(slot->tokens, tokens, size);
  slot->length = (uint16_t)length; slot->size = (uint16_t)size; slot->columns = (uint16_t)columns; slot->revision = (uint16_t)revision;
  slot->used = 1; slot->first = (uint8_t)first; slot->solid = (uint8_t)solid; slot->last = (uint8_t)last; slot->last_size = (uint8_t)(length - last);
  return 1;
}

static inline uint32_t printable(const uint8_t *bytes, uint32_t at, uint32_t end) {
  const uint64_t ones = 0x0101010101010101u, tops = 0x8080808080808080u;
  uint32_t start = at;
  while (at + 8 <= end) {
    uint64_t word;
    memcpy(&word, bytes + at, 8);
    /* no byte with its top bit set, below 0x20 or equal to 0x7f */
    if ((word | (word - ones * 0x20) | (word + ones)) & tops) break;
    at += 8;
  }
  while (at < end && bytes[at] >= 0x20 && bytes[at] < 0x7f) ++at;
  return at - start;
}

/* The bytes of a well-formed character, or 0. */
static inline uint32_t decode(const uint8_t *b, uint32_t left, uint32_t *codepoint) {
  uint32_t a = b[0];
  if (a >= 0xc2 && a < 0xe0) {
    if (left < 2 || (b[1] & 0xc0) != 0x80) return 0;
    *codepoint = (a & 31) << 6 | (b[1] & 63);
    return 2;
  }
  if (a >= 0xe0 && a < 0xf0) {
    if (left < 3 || (b[1] & 0xc0) != 0x80 || (b[2] & 0xc0) != 0x80) return 0;
    uint32_t value = (a & 15) << 12 | (uint32_t)(b[1] & 63) << 6 | (b[2] & 63);
    if (value < 0x800 || (value >= 0xd800 && value < 0xe000)) return 0;
    *codepoint = value;
    return 3;
  }
  if (a >= 0xf0 && a < 0xf5) {
    if (left < 4 || (b[1] & 0xc0) != 0x80 || (b[2] & 0xc0) != 0x80 || (b[3] & 0xc0) != 0x80) return 0;
    uint32_t value = (a & 7) << 18 | (uint32_t)(b[1] & 63) << 12 | (uint32_t)(b[2] & 63) << 6 | (b[3] & 63);
    if (value < 0x10000 || value > 0x10ffff) return 0;
    *codepoint = value;
    return 4;
  }
  return 0;
}

static inline uint32_t put(uint8_t *buffer, uint32_t at, uint32_t value) {
  while (value >= 128) { buffer[at++] = (uint8_t)(value | 128); value >>= 7; }
  buffer[at++] = (uint8_t)value;
  return at;
}

typedef struct {
  uint32_t text, runs, count, run, blanks, revision;
  int32_t current;
  int plain, printed;
} row_writer;

/* What this chunk calls a style. `chunk_bytes` leaves room for the styles of one more row. */
static inline int32_t name(KiwiFlood *f, int32_t style) {
  style = f->alias[style];
  if (!f->styles) return style;
  if (f->known[style] < 0) { f->styles[f->style_count] = f->catalog[style]; f->known[style] = (int32_t)f->style_count++; }
  return f->known[style];
}

static inline void restyle(KiwiFlood *f, row_writer *w, int32_t style, uint32_t cells) {
  if (style != w->current) {
    if (w->run) { w->runs = put(f->runs, put(f->runs, w->runs, (uint32_t)w->current), w->run); w->count++; }
    w->current = style; w->run = 0;
  }
  w->run += cells;
}

static inline void flush_blanks(KiwiFlood *f, row_writer *w) {
  if (!w->blanks) return;
  f->text[w->text++] = 0;
  w->text = put(f->text, w->text, w->blanks);
  w->blanks = 0; w->plain = 0;
}

static void finish_row(KiwiFlood *f, row_writer *w, uint32_t columns, int wrapped) {
  if (w->blanks && w->current == name(f, 0)) { /* default blanks at the end are not stored */
    uint32_t dropped = w->blanks < w->run ? w->blanks : w->run;
    w->blanks -= dropped; w->run -= dropped; columns -= dropped;
  }
  flush_blanks(f, w);
  if (w->run) { w->runs = put(f->runs, put(f->runs, w->runs, (uint32_t)w->current), w->run); w->count++; }
  uint32_t at = f->used, flags = (wrapped ? WRAPPED : 0) | (w->plain ? ASCII : 0);
  kiwi_history_row *entry = &f->index[f->chunk_rows++];
  if (w->printed && f->region) { at = put(f->body, put(f->body, at, 1), f->region); flags |= REGIONS; f->attached++; }
  if (w->revision) { at = put(f->body, at, w->revision); flags |= REVISION; }
  at = put(f->body, at, w->count);
  memcpy(f->body + at, f->runs, w->runs); at += w->runs;
  memcpy(f->body + at, f->text, w->text); at += w->text;
  *entry = (kiwi_history_row){ f->used, f->line_id++, (uint16_t)columns, (uint16_t)flags };
  f->used = at;
  if (wrapped) f->wrapped = 1;
  if (columns > f->widest) f->widest = columns;
}

/* The bytes from `at` that may form one character or a few: a first one, those that join it, and
 * those that an open one may join. 0 when that cannot be told here; *ask when Lua must say first. */
static inline uint32_t span_length(KiwiFlood *f, uint32_t at, uint32_t end, uint32_t size, uint32_t kind, uint32_t *open, int *ask) {
  uint32_t next = at + size;
  *ask = 0; *open = kind == STARTS_OPEN;
  while (next < end && f->bytes[next] >= 0x80) {
    uint32_t codepoint, bytes = decode(f->bytes + next, end - next, &codepoint);
    if (!bytes) return 0;
    uint32_t class = f->widths[codepoint];
    if (class == UNKNOWN) { f->codepoint = codepoint; *ask = 1; return 0; }
    if (class == REFUSED || (class != EXTENDS && class != EXTENDS_OPEN && !*open)) break;
    if (class != EXTENDS) *open = class == EXTENDS_OPEN || class == STARTS_OPEN;
    next += bytes;
    if (next - at > KIWI_FLOOD_SPAN) return 0;
  }
  return next - at;
}

static inline int keep_step(KiwiFlood *f, uint32_t to, uint32_t length) {
  if (f->step_count == f->step_room) {
    uint32_t room = f->step_room ? f->step_room * 2 : 4096;
    step *steps = realloc(f->steps, room * sizeof(step));
    if (!steps) return 0;
    f->steps = steps; f->step_room = room;
  }
  f->steps[f->step_count++] = (step){ (uint16_t)to, (uint16_t)length };
  return 1;
}

/* Walk the output. Without `emit` it only finds where rows start and where the
 * lane ends; with it, rows before `finish` are written. Both see the same rows. */
static inline __attribute__((always_inline)) int walk(KiwiFlood *f, const int emit) {
  enum { ERASE = 0xffff };
  const uint8_t *bytes = f->bytes;
  const uint32_t end = emit ? f->finish : f->length;
  const int32_t columns = f->columns;
  const int spans = emit && f->spanned; /* the scan goes back when something joins; writing looks ahead */
  uint32_t at = f->at, row_at = at;
  int32_t style = f->style, column = emit ? 0 : f->column, tail = -1, tail_from = 0;
  uint32_t before = 0, after = UINT32_MAX; /* where the last character starts and ends */
  int32_t before_column = 0;
  row_writer w = { .current = -1, .plain = 1 };
  if (!emit && !f->starts) {
    f->ring[0] = (row_start){ .at = at, .style = style }; f->starts = 1;
    f->last_size = f->open = f->spanned = f->printed = f->row_printed = f->step_count = f->step_at = 0;
  }

#define ASK(reason) do { f->at = at; f->style = style; f->column = column; return reason; } while (0) /* only the scan does */
#define ERASED(count, from) do { /* cells nothing was printed in */ \
    restyle(f, &w, name(f, tail >= 0 && (from) >= tail_from ? tail : 0), (count)); w.blanks += (count); } while (0)
#define PRINTED(where, size) do { /* before the cursor moves on */ \
    if (emit) w.printed = 1; else { f->last_at = (where); f->last_size = (size); f->row_printed = 1; } } while (0)
#define END_ROW(is_wrapped, next) do { \
    if (emit) { \
      uint32_t used_ = (uint32_t)column; \
      if (tail > 0 && column < columns) { ERASED((uint32_t)(columns - column), column); used_ = (uint32_t)columns; } \
      finish_row(f, &w, used_, is_wrapped); \
      w = (row_writer){ .current = -1, .plain = 1 }; row_at = (next); \
    } else { \
      f->printed += f->row_printed; f->row_printed = 0; \
      f->ring[f->starts % (uint32_t)f->rows] = (row_start){ (next), f->last_at, f->last_size, f->printed, f->step_count, style }; f->starts++; } \
    column = 0; tail = -1; \
    if (emit && (next) >= end) { f->at = (next); f->style = style; return KIWI_FLOOD_DONE; } \
    if (emit && (f->chunk_rows == f->rows_per_chunk || f->used + f->chunk_rows * (uint32_t)sizeof(kiwi_history_row) \
        + (f->styles ? f->style_count * (uint32_t)sizeof(history_style) : 0) >= f->chunk_bytes)) \
      { f->at = (next); f->style = style; return KIWI_FLOOD_FULL; } } while (0)

  while (at < end) {
    uint8_t byte = bytes[at];
    uint32_t codepoint, size, width, joined = 0, open = 0;
    if (byte >= 0x20 && byte < 0x7f) {
      uint32_t run = printable(bytes, at, end);
      if (spans && at + run < end && bytes[at + run] >= 0x80) { /* something may join the last one */
        int ask;
        joined = span_length(f, at + run - 1, end, 1, NARROW, &open, &ask);
        if (joined > 1) run--;
        else joined = 0;
      }
      while (run) {
        if (column == columns) END_ROW(1, at);
        uint32_t take = (uint32_t)(columns - column) < run ? (uint32_t)(columns - column) : run;
        if (emit) {
          flush_blanks(f, &w);
          restyle(f, &w, name(f, style), take);
          if (take <= 32 && at + 32 <= f->length) { memcpy(f->text + w.text, bytes + at, 16); memcpy(f->text + w.text + 16, bytes + at + 16, 16); }
          else memcpy(f->text + w.text, bytes + at, take);
          w.text += take; w.revision += take;
        } else f->open = 0;
        PRINTED(at + take - 1, 1);
        column += (int32_t)take; at += take; run -= take;
      }
      if (joined) goto join;
      before = at - 1; after = at; before_column = column - 1;
      continue;
    } else if (byte >= 0xc2) {
      size = decode(bytes + at, end - at, &codepoint);
      if (!size) break;
      width = f->widths[codepoint];
      if (width == UNKNOWN) {
        if (after == at) { at = before; column = before_column; } /* it may turn out to join that one */
        f->codepoint = codepoint; ASK(KIWI_FLOOD_WIDTH);
      }
      if (width == REFUSED) break;
      if (!emit) {
        if (f->open) break; /* it may join what came before a change of style */
        if (width >= EXTENDS) {
          if (width != STARTS_OPEN) {
            if (after != at) break; /* what it joins is before a change of style, or nothing */
            size = at - before; at = before; column = before_column; after = UINT32_MAX;
          }
          int ask;
          joined = span_length(f, at, end, size, width, &open, &ask);
          if (ask) ASK(KIWI_FLOOD_WIDTH);
          if (joined == 0) break;
          goto join;
        }
      } else if (width == STARTS_OPEN || (spans && at + size < end && bytes[at + size] >= 0x80)) {
        int ask;
        joined = span_length(f, at, end, size, width, &open, &ask);
        if (width == STARTS_OPEN || joined > size) goto join;
      }
      if (column + (int32_t)width > columns) {
        if (width > (uint32_t)columns) break;
        END_ROW(1, at);
      }
      if (emit) {
        flush_blanks(f, &w);
        restyle(f, &w, name(f, style), width);
        if (width == 2) f->text[w.text++] = 1;
        if (at + 4 <= f->length) memcpy(f->text + w.text, bytes + at, 4);
        else memcpy(f->text + w.text, bytes + at, size);
        w.text += size; w.revision += width; w.plain = 0;
      }
      PRINTED(at, size);
      before = at; before_column = column;
      column += (int32_t)width; at += size; after = at;
      continue;
    } else if (byte == 0x0d) {
      uint32_t next = at + 1;
      while (next < end && bytes[next] == 0x0d) ++next;
      if (next >= end || bytes[next] != 0x0a) break;
      at = next + 1;
      if (!emit) f->open = 0;
      END_ROW(0, at);
      continue;
    } else if (byte == 0x0a) {
      if (column != 0) break;
      at++;
      if (!emit) f->open = 0;
      END_ROW(0, at);
      continue;
    } else if (byte == 0x09) {
      if (column == columns) break; /* at the edge, waiting to wrap */
      int32_t target = column + 1;
      while (target < columns - 1 && !f->tabs[target]) ++target;
      if (target > columns - 1) target = columns - 1;
      if (emit && target > column) {
        int32_t from = column, middle = tail >= 0 && tail_from > from && tail_from < target ? tail_from : target;
        ERASED((uint32_t)(middle - from), from);
        if (middle < target) ERASED((uint32_t)(target - middle), middle);
      }
      column = target; at++;
      continue;
    } else if (byte == 0x1b) {
      if (emit) { /* the scan has read it */
        step taken = f->steps[f->step_at++];
        if (taken.to != ERASE) style = taken.to;
        else { /* State clears a cell before it writes the style, and counts what changes */
          w.revision += (uint32_t)(columns - column) * ((tail > 0 && f->alias[tail] != 0) + (f->alias[style] != 0));
          tail = style; tail_from = column;
        }
        at += taken.length;
        continue;
      }
      uint32_t stop = at + 2;
      if (stop >= end || bytes[at + 1] != '[') break;
      while (stop < end && ((bytes[stop] >= '0' && bytes[stop] <= ';'))) ++stop;
      if (stop >= end) break;
      uint32_t length = stop + 1 - at;
      if (bytes[stop] == 'm' && length <= KIWI_FLOOD_SEQUENCE) {
        transition *slot = find(f, style, bytes + at, length);
        if (!slot) break;
        if (!slot->used) { f->sequence = at; f->sequence_length = length; f->keep_style = style; ASK(KIWI_FLOOD_STYLE); }
        if (!keep_step(f, slot->to, length)) break;
        style = slot->to;
      } else if (bytes[stop] == 'K' && (length == 3 || (length == 4 && bytes[at + 2] == '0'))) {
        if (column == columns || !keep_step(f, ERASE, length)) break;
      } else break;
      at = stop + 1;
      continue;
    } else break;

  join: {
      if (!f->spans && !(f->spans = calloc(KIWI_FLOOD_SPANS, sizeof(span)))) break;
      span *slot = find_span(f, bytes + at, joined);
      if (!slot || !slot->used) { f->sequence = at; f->sequence_length = joined; ASK(KIWI_FLOOD_SPAN_MEANING); }
      int32_t needed = (int32_t)slot->columns + !slot->solid;
      if (!slot->columns || needed > columns) break;
      if (column + slot->first > columns) END_ROW(1, at);
      /* one that changes width on the way, or several, are left to Lua where the row might end among them */
      if (column + needed > columns) break;
      if (emit) {
        flush_blanks(f, &w);
        restyle(f, &w, name(f, style), slot->columns);
        memcpy(f->text + w.text, slot->tokens, slot->size);
        w.text += slot->size; w.revision += slot->revision; w.plain = 0;
      } else { f->open = open; f->spanned = 1; }
      PRINTED(at + slot->last, slot->last_size);
      column += slot->columns; at += joined;
    }
  }
  if (emit && at > row_at) END_ROW(1, at); /* it goes on in the next row */
  if (!emit) f->stop = at;
  return KIWI_FLOOD_DONE;
#undef ASK
#undef ERASED
#undef PRINTED
#undef END_ROW
}

/* Find the rows. On DONE, `keep` is where the last one starts, and `show` where
 * the `rows` - 1 before it do, or as many as there are. */
int kiwi_flood_scan(KiwiFlood *f) {
  if (f->ring_rows != f->rows) {
    row_start *ring = realloc(f->ring, (size_t)f->rows * sizeof(row_start));
    if (!ring) return -1;
    f->ring = ring; f->ring_rows = f->rows;
  }
  uint32_t scratch = (uint32_t)f->columns * 64 + 192; /* a joined character takes up to 52 bytes a column */
  if (f->scratch < scratch) {
    uint8_t *text = realloc(f->text, scratch);
    if (text) f->text = text;
    uint8_t *runs = realloc(f->runs, scratch);
    if (runs) f->runs = runs;
    if (!text || !runs) return -1;
    f->scratch = scratch;
  }
  int result = walk(f, 0);
  if (result == KIWI_FLOOD_DONE) {
    uint32_t rows = (uint32_t)f->rows, shown = f->starts < rows ? f->starts : rows;
    row_start last = f->ring[(f->starts - 1) % rows], first = f->ring[(f->starts - shown) % rows];
    f->keep = last.at; f->keep_style = last.style; f->last_at = last.last_at; f->last_size = last.last_size;
    f->show = first.at; f->passed = first.printed;
  }
  return result;
}

/* Write rows up to `finish` until it or the end of the chunk. */
int kiwi_flood_write(KiwiFlood *f) { return f->at >= f->finish ? KIWI_FLOOD_DONE : walk(f, 1); }

/* The rows before `show` are not wanted: write from there. */
void kiwi_flood_skip(KiwiFlood *f) {
  uint32_t rows = (uint32_t)f->rows, shown = f->starts < rows ? f->starts : rows;
  row_start first = f->ring[(f->starts - shown) % rows];
  f->at = first.at; f->style = first.style; f->step_at = first.steps;
}
