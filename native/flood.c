/* The fast lane for a program printing faster than anyone reads. It understands
 * printable text, SGR, tabs, CR LF and erase-to-end-of-line, and writes rows that
 * would only scroll past straight into the compact history format of
 * src/kiwi/terminal/history_codec.lua. Anything else stops it, and Lua goes on.
 * Lua also decides what every style and character width means; this file only
 * remembers the answers. */
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { KIWI_FLOOD_STYLES = 4096, KIWI_FLOOD_SLOTS = 16384, KIWI_FLOOD_SEQUENCE = 48 };
/* What Lua is asked: what a sequence or a character means, or a style's number in this chunk. */
enum { KIWI_FLOOD_DONE, KIWI_FLOOD_FULL, KIWI_FLOOD_STYLE, KIWI_FLOOD_WIDTH, KIWI_FLOOD_INTERN };
enum { WRAPPED = 1, REGIONS = 4, REVISION = 16, ASCII = 32 };

typedef struct { uint32_t offset, line_id; uint16_t columns, flags; } kiwi_history_row;
typedef struct { uint8_t bytes[KIWI_FLOOD_SEQUENCE]; uint16_t length, from, to, used; } transition;
typedef struct { uint32_t at; int32_t style; } row_start;

typedef struct {
  /* set by Lua */
  const uint8_t *bytes;
  uint32_t length, at;          /* the end of the output, and where to start */
  int32_t columns, rows, style; /* the style at `at` */
  const uint8_t *tabs;          /* one byte per column */
  uint8_t *widths;              /* per codepoint: 0 unknown, 1 or 2 columns, 3 not for this lane */
  uint32_t region;              /* the open command, or 0 */
  /* the chunk being filled */
  kiwi_history_row *index;
  uint8_t *body;
  uint32_t used, chunk_rows, rows_per_chunk, chunk_bytes, style_bytes;
  uint32_t line_id;             /* of the next row */
  /* what Lua is asked for or told */
  uint32_t codepoint, sequence, sequence_length, attached, wrapped, widest;
  uint32_t starts, stop, keep;  /* rows begun, where the lane ends, where Lua goes on */
  int32_t keep_style, column;   /* `column`: where the scan goes on after a question */
  uint32_t last_at, last_size;  /* the last character written, for a repeat (REP) after blank lines */
  /* private */
  int32_t *known;               /* style in this chunk, by style; -1 unknown. 0 is a cell nobody wrote */
  transition *slots;
  row_start *ring;
  int32_t ring_rows;
  uint8_t *text, *runs;
  uint32_t scratch;
} KiwiFlood;

KiwiFlood *kiwi_flood_new(void) {
  KiwiFlood *f = calloc(1, sizeof(*f));
  if (!f) return NULL;
  f->known = malloc(KIWI_FLOOD_STYLES * sizeof(int32_t));
  f->slots = calloc(KIWI_FLOOD_SLOTS, sizeof(transition));
  if (f->known && f->slots) return f;
  free(f->known); free(f->slots); free(f);
  return NULL;
}

void kiwi_flood_free(KiwiFlood *f) {
  if (!f) return;
  free(f->known); free(f->slots); free(f->ring); free(f->text); free(f->runs); free(f);
}

void kiwi_flood_forget_styles(KiwiFlood *f) { memset(f->slots, 0, KIWI_FLOOD_SLOTS * sizeof(transition)); }
void kiwi_flood_new_chunk(KiwiFlood *f) { memset(f->known, 0xff, KIWI_FLOOD_STYLES * sizeof(int32_t)); }
void kiwi_flood_know(KiwiFlood *f, int32_t style, int32_t number) { f->known[style] = number; }

static transition *find(KiwiFlood *f, int32_t from, const uint8_t *bytes, uint32_t length) {
  uint32_t hash = 2166136261u ^ (uint32_t)from * 2654435761u;
  for (uint32_t i = 0; i < length; ++i) hash = (hash ^ bytes[i]) * 16777619u;
  hash ^= hash >> 15;
  for (uint32_t probe = 0; probe < 32; ++probe) {
    transition *slot = &f->slots[(hash + probe) & (KIWI_FLOOD_SLOTS - 1)];
    if (!slot->used || (slot->from == from && slot->length == length && memcmp(slot->bytes, bytes, length) == 0)) return slot;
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
  int plain;
} row_writer;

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
  if (w->blanks && w->current == f->known[0]) { /* default blanks at the end are not stored */
    uint32_t dropped = w->blanks < w->run ? w->blanks : w->run;
    w->blanks -= dropped; w->run -= dropped; columns -= dropped;
  }
  flush_blanks(f, w);
  if (w->run) { w->runs = put(f->runs, put(f->runs, w->runs, (uint32_t)w->current), w->run); w->count++; }
  uint32_t at = f->used, flags = (wrapped ? WRAPPED : 0) | (w->plain ? ASCII : 0);
  kiwi_history_row *entry = &f->index[f->chunk_rows++];
  if (w->revision) {
    if (f->region) { at = put(f->body, put(f->body, at, 1), f->region); flags |= REGIONS; f->attached++; }
    at = put(f->body, at, w->revision); flags |= REVISION;
  }
  at = put(f->body, at, w->count);
  memcpy(f->body + at, f->runs, w->runs); at += w->runs;
  memcpy(f->body + at, f->text, w->text); at += w->text;
  *entry = (kiwi_history_row){ f->used, f->line_id++, (uint16_t)columns, (uint16_t)flags };
  f->used = at;
  if (wrapped) f->wrapped = 1;
  if (columns > f->widest) f->widest = columns;
}

/* Walk the output. Without `emit` it only finds where rows start and where the
 * lane ends; with it, rows before `keep` are written. Both see the same rows. */
static inline __attribute__((always_inline)) int walk(KiwiFlood *f, const int emit) {
  const uint8_t *bytes = f->bytes;
  const uint32_t end = emit ? f->keep : f->length;
  const int32_t columns = f->columns;
  uint32_t at = f->at, row_at = at;
  int32_t style = f->style, column = emit ? 0 : f->column, tail = -1, tail_from = 0, row_style = style;
  row_writer w = { .current = -1, .plain = 1 };
  if (!emit && !f->starts) { f->ring[0] = (row_start){ at, style }; f->starts = 1; }

#define ASK(reason) do { \
    if (emit) { f->at = row_at; f->style = row_style; } /* the row is written again from its start */ \
    else { f->at = at; f->style = style; f->column = column; } \
    return reason; } while (0)
#define ERASED(count, from) do { /* cells nothing was printed in */ \
    restyle(f, &w, f->known[tail >= 0 && (from) >= tail_from ? tail : 0], (count)); w.blanks += (count); } while (0)
#define END_ROW(is_wrapped, next) do { \
    if (emit) { \
      uint32_t used_ = (uint32_t)column; \
      if (tail > 0 && column < columns) { ERASED((uint32_t)(columns - column), column); used_ = (uint32_t)columns; } \
      finish_row(f, &w, used_, is_wrapped); \
      w = (row_writer){ .current = -1, .plain = 1 }; row_at = (next); row_style = style; \
    } else { f->ring[f->starts % (uint32_t)f->rows] = (row_start){ (next), style }; f->starts++; } \
    column = 0; tail = -1; \
    if (emit && (next) >= end) { f->at = (next); f->style = style; return KIWI_FLOOD_DONE; } \
    if (emit && (f->chunk_rows == f->rows_per_chunk || \
        f->used + f->chunk_rows * (uint32_t)sizeof(kiwi_history_row) + f->style_bytes >= f->chunk_bytes)) \
      { f->at = (next); f->style = style; return KIWI_FLOOD_FULL; } } while (0)

  while (at < end) {
    uint8_t byte = bytes[at];
    if (byte >= 0x20 && byte < 0x7f) {
      uint32_t run = printable(bytes, at, end);
      while (run) {
        if (column == columns) END_ROW(1, at);
        uint32_t take = (uint32_t)(columns - column) < run ? (uint32_t)(columns - column) : run;
        if (emit) {
          if (f->known[style] < 0) { f->sequence = (uint32_t)style; ASK(KIWI_FLOOD_INTERN); }
          flush_blanks(f, &w);
          restyle(f, &w, f->known[style], take);
          memcpy(f->text + w.text, bytes + at, take);
          w.text += take; w.revision += take;
          f->last_at = at + take - 1; f->last_size = 1;
        }
        column += (int32_t)take; at += take; run -= take;
      }
    } else if (byte >= 0xc2) {
      uint32_t codepoint, size = decode(bytes + at, end - at, &codepoint);
      if (!size) break;
      uint32_t width = f->widths[codepoint];
      if (width == 0) { f->codepoint = codepoint; ASK(KIWI_FLOOD_WIDTH); }
      if (width == 3) break;
      if (column + (int32_t)width > columns) {
        if (width > (uint32_t)columns) break;
        END_ROW(1, at);
      }
      if (emit) {
        if (f->known[style] < 0) { f->sequence = (uint32_t)style; ASK(KIWI_FLOOD_INTERN); }
        flush_blanks(f, &w);
        restyle(f, &w, f->known[style], width);
        if (width == 2) f->text[w.text++] = 1;
        memcpy(f->text + w.text, bytes + at, size);
        w.text += size; w.revision += width; w.plain = 0;
        f->last_at = at; f->last_size = size;
      }
      column += (int32_t)width; at += size;
    } else if (byte == 0x0d) {
      uint32_t next = at + 1;
      while (next < end && bytes[next] == 0x0d) ++next;
      if (next >= end || bytes[next] != 0x0a) break;
      at = next + 1;
      END_ROW(0, at);
    } else if (byte == 0x0a) {
      if (column != 0) break;
      at++;
      END_ROW(0, at);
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
    } else if (byte == 0x1b) {
      uint32_t stop = at + 2;
      if (stop >= end || bytes[at + 1] != '[') break;
      while (stop < end && ((bytes[stop] >= '0' && bytes[stop] <= ';'))) ++stop;
      if (stop >= end) break;
      uint32_t length = stop + 1 - at;
      if (bytes[stop] == 'm' && length <= KIWI_FLOOD_SEQUENCE) {
        transition *slot = find(f, style, bytes + at, length);
        if (!slot) break;
        if (!slot->used) { f->sequence = at; f->sequence_length = length; f->keep_style = style; ASK(KIWI_FLOOD_STYLE); }
        style = slot->to;
      } else if (bytes[stop] == 'K' && (length == 3 || (length == 4 && bytes[at + 2] == '0'))) {
        if (column == columns) break;
        if (emit && f->known[style] < 0) { f->sequence = (uint32_t)style; ASK(KIWI_FLOOD_INTERN); }
        tail = style; tail_from = column;
      } else break;
      at = stop + 1;
    } else break;
  }
  if (emit && at > row_at) END_ROW(1, at); /* it goes on in the first row kept */
  if (!emit) f->stop = at;
  return KIWI_FLOOD_DONE;
#undef ASK
#undef ERASED
#undef END_ROW
}

/* Find the rows. On DONE, `keep` is where the last screenful starts, and
 * starts - rows is how many rows come before it. */
int kiwi_flood_scan(KiwiFlood *f) {
  if (f->ring_rows != f->rows) {
    row_start *ring = realloc(f->ring, (size_t)f->rows * sizeof(row_start));
    if (!ring) return -1;
    f->ring = ring; f->ring_rows = f->rows;
  }
  uint32_t scratch = (uint32_t)f->columns * 16 + 64;
  if (f->scratch < scratch) {
    uint8_t *text = realloc(f->text, scratch);
    if (text) f->text = text;
    uint8_t *runs = realloc(f->runs, scratch);
    if (runs) f->runs = runs;
    if (!text || !runs) return -1;
    f->scratch = scratch;
  }
  int result = walk(f, 0);
  if (result == KIWI_FLOOD_DONE && f->starts > (uint32_t)f->rows) {
    row_start start = f->ring[f->starts % (uint32_t)f->rows];
    f->keep = start.at; f->keep_style = start.style;
  }
  return result;
}

/* Write rows up to `keep` until it, the end of the chunk or a question. */
int kiwi_flood_write(KiwiFlood *f) { return f->at >= f->keep ? KIWI_FLOOD_DONE : walk(f, 1); }
