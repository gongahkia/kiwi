/* Memory for a pane's history and rewind data. macOS keeps what free() gets back,
 * so a pane that printed a lot once would hold that much for as long as Kiwi runs.
 * These blocks are made and dropped in order, oldest first: each pane cuts them from
 * slabs of its own, and a slab goes back to the system with its last block. */
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/mman.h>

enum { SLAB_BYTES = 256 * 1024 };

typedef struct KiwiSlabs KiwiSlabs;
typedef struct slab { KiwiSlabs *owner; struct slab *next, *previous; size_t size, used; uint32_t blocks; } slab;
typedef struct { slab *from; uint64_t unused; } header; /* 16 bytes: libcompression needs that alignment */
struct KiwiSlabs { slab *all, *open, *spare; size_t bytes; };
_Static_assert(sizeof(header) == 16 && sizeof(slab) % 16 == 0, "blocks start at multiples of 16");

KiwiSlabs *kiwi_slabs_new(void) { return calloc(1, sizeof(KiwiSlabs)); }
size_t kiwi_slabs_bytes(const KiwiSlabs *slabs) { return slabs->bytes; }

static void drop(slab *s) {
  KiwiSlabs *owner = s->owner;
  if (owner) {
    if (s->next) s->next->previous = s->previous;
    if (s->previous) s->previous->next = s->next; else owner->all = s->next;
    owner->bytes -= s->size;
  }
  munmap(s, s->size);
}

/* Blocks still held stay, and with them their slabs. */
void kiwi_slabs_free(KiwiSlabs *slabs) {
  if (!slabs) return;
  for (slab *s = slabs->all, *next; s; s = next) {
    next = s->next;
    s->owner = NULL;
    if (!s->blocks) munmap(s, s->size);
  }
  free(slabs);
}

static slab *make(KiwiSlabs *slabs, size_t size) {
  slab *s = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (s == MAP_FAILED) return NULL;
  *s = (slab){ .owner = slabs, .next = slabs->all, .size = size, .used = sizeof(slab) };
  if (slabs->all) slabs->all->previous = s;
  slabs->all = s; slabs->bytes += size;
  return s;
}

void *kiwi_slabs_take(KiwiSlabs *slabs, size_t bytes) {
  if (bytes > SIZE_MAX / 2) return NULL;
  size_t needed = (sizeof(header) + bytes + 15) & ~(size_t)15;
  slab *s = slabs->open;
  if (needed > SLAB_BYTES / 2) s = make(slabs, (needed + sizeof(slab) + 16383) & ~(size_t)16383); /* one of its own */
  else if (!s || s->used + needed > s->size) {
    slab *full = s;
    if (slabs->spare) { s = slabs->spare; slabs->spare = NULL; }
    else s = make(slabs, SLAB_BYTES);
    if (s) slabs->open = s;
    if (s && full && !full->blocks) drop(full);
  }
  if (!s) return NULL;
  header *block = (header *)((uint8_t *)s + s->used);
  block->from = s;
  s->used += needed; s->blocks++;
  return block + 1;
}

void kiwi_slabs_give(void *bytes) {
  if (!bytes) return;
  slab *s = ((header *)bytes - 1)->from;
  if (--s->blocks) return;
  KiwiSlabs *owner = s->owner;
  if (!owner) { munmap(s, s->size); return; }
  s->used = sizeof(slab);
  if (s == owner->open) return;
  if (s->size == SLAB_BYTES && !owner->spare) owner->spare = s; /* steady output then needs no new one */
  else drop(s);
}
