/* The text of history rows, for searching every pane at once. Reads the format that
 * src/kiwi/terminal/history_codec.lua describes and writes UTF-8, one byte run per row:
 * a wrapped row runs on into the next one, any other ends with a newline. */
#include <stdint.h>
#include <string.h>

enum { WRAPPED = 1, REGIONS = 4, KITTY = 8, REVISION = 16 };
typedef struct { uint32_t offset, line_id; uint16_t columns, flags; } kiwi_history_row;

static uint32_t varint(const uint8_t *body, uint32_t *at) {
  uint32_t value = 0, shift = 0, byte;
  do { byte = body[(*at)++]; if (shift < 32) value |= (byte & 127) << shift; shift += 7; } while (byte >= 128);
  return value;
}
static void skip_ids(const uint8_t *body, uint32_t *at) { for (uint32_t n = varint(body, at); n > 0; n--) varint(body, at); }
static uint32_t sequence(uint8_t lead) { return lead < 0x80 ? 1 : lead < 0xe0 ? 2 : lead < 0xf0 ? 3 : 4; }

/* Rows [from, from + count) into `out`; starts[i] is where row i begins and starts[count] the end.
 * Rows are `columns` wide; erased cells at their end are not stored. Returns how many rows fitted. Erased
 * cells are spaces, and none are written at a line's end. */
uint32_t kiwi_history_text(const kiwi_history_row *index, const uint8_t *body, uint32_t from, uint32_t count, uint32_t columns,
                           uint8_t *out, uint32_t capacity, uint32_t *starts) {
  uint32_t used = 0;
  for (uint32_t row = 0; row < count; row++) {
    const kiwi_history_row *entry = index + from + row;
    uint32_t at = entry->offset, column = 0;
    starts[row] = used;
    if (entry->flags & REGIONS) skip_ids(body, &at);
    if (entry->flags & KITTY) skip_ids(body, &at);
    if (entry->flags & REVISION) varint(body, &at);
    for (uint32_t runs = varint(body, &at); runs > 0; runs--) { varint(body, &at); varint(body, &at); }
    while (column < entry->columns) {
      uint8_t lead = body[at];
      uint32_t length, from_byte, width = 1;
      if (lead >= 0x20 && lead < 0x7f) { length = 1; from_byte = at++; }
      else if (lead == 0) {
        at++;
        length = varint(body, &at);
        if (length > capacity - used) { starts[row + 1] = used; return row; }
        memset(out + used, ' ', length);
        used += length; column += length;
        continue;
      } else if (lead == 1) { width = 2; length = sequence(body[at + 1]); from_byte = at + 1; at += 1 + length; }
      else if (lead == 2) { width = body[at + 1]; at += 2; length = varint(body, &at); from_byte = at; at += length; }
      else if (lead == 3) {
        uint8_t bits = body[at + 2];
        at += 3; length = varint(body, &at); from_byte = at; at += length;
        if (bits & 1) skip_ids(body, &at);
        if (bits & 2) { uint32_t shown = varint(body, &at); at += shown; }
        if (bits & 4) varint(body, &at);
        width = bits & 32 ? 2 : 1;
      } else { length = sequence(lead); from_byte = at; at += length; }
      if (length > capacity - used) { starts[row + 1] = used; return row; }
      memcpy(out + used, body + from_byte, length);
      used += length; column += width ? width : 1;
    }
    if (entry->flags & WRAPPED) {
      uint32_t missing = columns > column ? columns - column : 0;
      if (missing > capacity - used) { starts[row + 1] = starts[row]; return row; }
      memset(out + used, ' ', missing);
      used += missing;
    } else {
      while (used > starts[row] && out[used - 1] == ' ') used--;
      if (used == capacity) { starts[row + 1] = starts[row]; return row; }
      out[used++] = '\n';
    }
    starts[row + 1] = used;
  }
  return count;
}
