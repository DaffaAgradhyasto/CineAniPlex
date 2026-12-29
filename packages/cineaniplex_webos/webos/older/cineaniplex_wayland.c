// CineAniPlex on an older webOS: between LG's Flutter embedder and the TV's Wayland library.
//
// The embedder talks to the TV's compositor through libwayland-client. It was built for
// webOS 26, and two things it does there an older TV cannot take:
//
//  * It sends every request with wl_proxy_marshal_flags, which came with Wayland 1.20.
//    webOS 23 and older have Wayland 1.11, where the same requests go through older calls.
//
//  * It asks the compositor for version 2 of "wl_webos_shell", the interface a webOS app gets
//    its window through, whatever version the compositor says it has. Version 2 is from the
//    middle of 2020; the sets before it have version 1, and a compositor asked for more than
//    it has ends the connection there and then: the app would be gone before its first
//    picture. Everything the embedder goes on to use of that interface was already in
//    version 1.
//
// In the package for older webOS the app's program names this library ahead of the TV's own
// (tool/webos/older.sh), so these two functions are the ones the whole app gets:
//
//   wl_proxy_marshal_flags   sends the request through whichever call the TV's library has;
//                            and when the request is "bind to this interface of the
//                            compositor", never with a higher version than the compositor
//                            offered.
//   wl_proxy_add_listener    passed straight on, except for the list of what the compositor
//                            offers (wl_registry): there it notes each interface's version on
//                            the way to whoever listens, which is how the first knows.
//
// And a third thing, the Magic Remote. An older TV's compositor offers several input "seats"
// (the Magic Remote, a USB mouse, ...) and names none of them, so the embedder makes a pointer
// on each but listens to the first one's only. The remote's pointer and wheel arrive on
// another, where nobody listens and the library drops them (an LG webOS 5.6 tester, 2026-11-27:
// "Add support for the Smart Magic remote's pointer and scroll function"). So every pointer
// the embedder makes (wl_seat.get_pointer) is given the listener it gave its first one, with
// the same data: the embedder's handlers are its window's, whichever seat a motion came from.
//
// On a TV that needs neither (webOS 26) nothing changes: the same requests go out through the
// TV's own call. Wayland's headers are not used: the few types below are the library's
// public, fixed layout. See webos/README.md, "Older webOS".

#define _GNU_SOURCE

#include <dlfcn.h>
#include <pthread.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define EXPORT __attribute__((visibility("default")))

struct wl_interface;
struct wl_proxy;
struct wl_array;

struct wl_message {
  const char *name;
  const char *signature;
  const struct wl_interface **types;
};

struct wl_interface {
  const char *name;
  int version;
  int method_count;
  const struct wl_message *methods;
  int event_count;
  const struct wl_message *events;
};

// (what every proxy begins with)
struct wl_object {
  const struct wl_interface *interface;
  const void *implementation;
  uint32_t id;
};

union wl_argument {
  int32_t i;
  uint32_t u;
  int32_t f;
  const char *s;
  struct wl_object *o;
  uint32_t n;
  struct wl_array *a;
  int32_t h;
};

#define CINEANIPLEX_MARSHAL_FLAG_DESTROY 1u
#define CINEANIPLEX_MAX_ARGS 20
#define CINEANIPLEX_REGISTRY_BIND 0u
#define CINEANIPLEX_POINTER_SET_CURSOR 0u

// ── the TV's own library, as much of it as this TV has ──

typedef void (*cineaniplex_listener)(void);

static struct {
  // Wayland 1.20 and later: one call for every request
  struct wl_proxy *(*array_flags)(struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, union wl_argument *);
  // Wayland 1.11: one call for a request that makes an object, one for a request that does not
  struct wl_proxy *(*array_constructor)(struct wl_proxy *, uint32_t, union wl_argument *, const struct wl_interface *, uint32_t);
  void (*array)(struct wl_proxy *, uint32_t, union wl_argument *);
  void (*destroy)(struct wl_proxy *);
  int (*add_listener)(struct wl_proxy *, cineaniplex_listener *, void *);
  uint32_t (*get_version)(struct wl_proxy *);  // (Wayland 1.10 and later)
} tv;

static pthread_once_t cineaniplex_looked = PTHREAD_ONCE_INIT;

static void cineaniplex_look(void) {
  // (the next library after this one that has the name: the TV's libwayland-client)
  tv.array_flags = (struct wl_proxy * (*)(struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, union wl_argument *))
      dlsym(RTLD_NEXT, "wl_proxy_marshal_array_flags");
  tv.array_constructor = (struct wl_proxy * (*)(struct wl_proxy *, uint32_t, union wl_argument *, const struct wl_interface *, uint32_t))
      dlsym(RTLD_NEXT, "wl_proxy_marshal_array_constructor_versioned");
  tv.array = (void (*)(struct wl_proxy *, uint32_t, union wl_argument *))dlsym(RTLD_NEXT, "wl_proxy_marshal_array");
  tv.destroy = (void (*)(struct wl_proxy *))dlsym(RTLD_NEXT, "wl_proxy_destroy");
  tv.add_listener = (int (*)(struct wl_proxy *, cineaniplex_listener *, void *))dlsym(RTLD_NEXT, "wl_proxy_add_listener");
  tv.get_version = (uint32_t (*)(struct wl_proxy *))dlsym(RTLD_NEXT, "wl_proxy_get_version");
  if (tv.add_listener == NULL || (tv.array_flags == NULL && (tv.array_constructor == NULL || tv.array == NULL || tv.destroy == NULL))) {
    fprintf(stderr, "[cineaniplex] the TV's Wayland library lacks what the app sends its requests with\n");
  }
}

// ── what the compositor offers, as each list of it (wl_registry) said ──

#define CINEANIPLEX_REGISTRIES 32
#define CINEANIPLEX_OFFERS 160

struct cineaniplex_registry {
  struct wl_proxy *registry;
  cineaniplex_listener *listener;  // whose list this is: {global, global_remove}
  int count;
  struct {
    uint32_t name;
    uint32_t version;
  } offers[CINEANIPLEX_OFFERS];
};

static pthread_mutex_t cineaniplex_lock = PTHREAD_MUTEX_INITIALIZER;
static struct cineaniplex_registry cineaniplex_registries[CINEANIPLEX_REGISTRIES];

static int cineaniplex_is_registry(struct wl_proxy *proxy) {
  const struct wl_interface *own = proxy == NULL ? NULL : ((const struct wl_object *)proxy)->interface;
  return own != NULL && own->name != NULL && strcmp(own->name, "wl_registry") == 0;
}

// (with the lock held)
static struct cineaniplex_registry *cineaniplex_find(struct wl_proxy *registry) {
  for (int i = 0; i < CINEANIPLEX_REGISTRIES; i++) {
    if (cineaniplex_registries[i].registry == registry) return &cineaniplex_registries[i];
  }
  return NULL;
}

// The version the compositor offered of the interface it numbered [name]; 0 when not known.
static uint32_t cineaniplex_offered(struct wl_proxy *registry, uint32_t name) {
  uint32_t version = 0;
  pthread_mutex_lock(&cineaniplex_lock);
  const struct cineaniplex_registry *r = cineaniplex_find(registry);
  if (r != NULL) {
    for (int i = 0; i < r->count; i++) {
      if (r->offers[i].name == name) {
        version = r->offers[i].version;
        break;
      }
    }
  }
  pthread_mutex_unlock(&cineaniplex_lock);
  return version;
}

static void cineaniplex_on_global(void *data, struct wl_proxy *registry, uint32_t name, const char *interface, uint32_t version) {
  cineaniplex_listener *listener = NULL;
  int first = 0;
  pthread_mutex_lock(&cineaniplex_lock);
  struct cineaniplex_registry *r = cineaniplex_find(registry);
  if (r != NULL) {
    listener = r->listener;
    first = r == &cineaniplex_registries[0];
    int at = 0;
    while (at < r->count && r->offers[at].name != name) at++;
    if (at < CINEANIPLEX_OFFERS) {
      r->offers[at].name = name;
      r->offers[at].version = version;
      if (at == r->count) r->count++;
    }
  }
  pthread_mutex_unlock(&cineaniplex_lock);
  // (for the record of the start: what this TV's compositor has, as the app's first list of
  // it says. Nobody here has an older TV to ask.)
  if (first) fprintf(stderr, "[cineaniplex] the compositor offers %s, version %u\n", interface != NULL ? interface : "?", version);
  if (listener != NULL && listener[0] != NULL) {
    ((void (*)(void *, struct wl_proxy *, uint32_t, const char *, uint32_t))listener[0])(data, registry, name, interface, version);
  }
}

static void cineaniplex_on_global_remove(void *data, struct wl_proxy *registry, uint32_t name) {
  cineaniplex_listener *listener = NULL;
  pthread_mutex_lock(&cineaniplex_lock);
  struct cineaniplex_registry *r = cineaniplex_find(registry);
  if (r != NULL) {
    listener = r->listener;
    for (int i = 0; i < r->count; i++) {
      if (r->offers[i].name == name) {
        r->offers[i] = r->offers[--r->count];
        break;
      }
    }
  }
  pthread_mutex_unlock(&cineaniplex_lock);
  if (listener != NULL && listener[1] != NULL) {
    ((void (*)(void *, struct wl_proxy *, uint32_t))listener[1])(data, registry, name);
  }
}

static cineaniplex_listener cineaniplex_registry_listener[2] = {(cineaniplex_listener)cineaniplex_on_global, (cineaniplex_listener)cineaniplex_on_global_remove};

// ── pointers on every seat (the Magic Remote: see the top of the file) ──

#define CINEANIPLEX_POINTERS 8

// Who a pointer's listener is from.
enum { CINEANIPLEX_NOBODY, CINEANIPLEX_GIVEN_HERE, CINEANIPLEX_EMBEDDERS, CINEANIPLEX_LEFT_ALONE };

static struct {
  struct wl_proxy *pointer;
  int listener;  // one of the above
} cineaniplex_pointers[CINEANIPLEX_POINTERS];
static int cineaniplex_pointer_count;
static cineaniplex_listener *cineaniplex_pointer_listener;  // the embedder's, from the first pointer it listened to
static void *cineaniplex_pointer_data;
static uint32_t cineaniplex_pointer_version;

static int cineaniplex_is(struct wl_proxy *proxy, const char *name) {
  const struct wl_interface *own = proxy == NULL ? NULL : ((const struct wl_object *)proxy)->interface;
  return own != NULL && own->name != NULL && strcmp(own->name, name) == 0;
}

static uint32_t cineaniplex_version(struct wl_proxy *proxy) { return tv.get_version != NULL ? tv.get_version(proxy) : 0; }

// (with the lock held) Gives the embedder's pointer listener to every pointer that has none.
// Only to a pointer of no newer version than the one it was written for: a newer one has
// events the listener has no place for.
static void cineaniplex_listen_to_every_pointer(void) {
  if (cineaniplex_pointer_listener == NULL) return;
  for (int i = 0; i < cineaniplex_pointer_count; i++) {
    if (cineaniplex_pointers[i].listener != CINEANIPLEX_NOBODY) continue;
    const uint32_t version = cineaniplex_version(cineaniplex_pointers[i].pointer);
    if (version != 0 && cineaniplex_pointer_version != 0 && version > cineaniplex_pointer_version) {
      cineaniplex_pointers[i].listener = CINEANIPLEX_LEFT_ALONE;
      fprintf(stderr, "[cineaniplex] a pointer of another seat is version %u, newer than the app's %u: not listened to\n", version, cineaniplex_pointer_version);
      continue;
    }
    if (tv.add_listener(cineaniplex_pointers[i].pointer, cineaniplex_pointer_listener, cineaniplex_pointer_data) == 0) {
      cineaniplex_pointers[i].listener = CINEANIPLEX_GIVEN_HERE;
      fprintf(stderr, "[cineaniplex] the pointer of another seat (%d) now reaches the app (a Magic Remote's, perhaps)\n", i);
    } else {
      cineaniplex_pointers[i].listener = CINEANIPLEX_LEFT_ALONE;
    }
  }
}

// A pointer the embedder just made on a seat.
static void cineaniplex_note_pointer(struct wl_proxy *pointer) {
  pthread_mutex_lock(&cineaniplex_lock);
  if (cineaniplex_pointer_count < CINEANIPLEX_POINTERS) {
    cineaniplex_pointers[cineaniplex_pointer_count].pointer = pointer;
    cineaniplex_pointers[cineaniplex_pointer_count].listener = CINEANIPLEX_NOBODY;
    cineaniplex_pointer_count++;
    cineaniplex_listen_to_every_pointer();
  }
  pthread_mutex_unlock(&cineaniplex_lock);
}

// The embedder listens to [pointer]: that is the listener every other pointer gets.
static int cineaniplex_pointer_listened(struct wl_proxy *pointer, cineaniplex_listener *implementation, void *data) {
  pthread_mutex_lock(&cineaniplex_lock);
  int at = -1;
  for (int i = 0; i < cineaniplex_pointer_count; i++) {
    if (cineaniplex_pointers[i].pointer == pointer) at = i;
  }
  int result;
  if (at >= 0 && cineaniplex_pointers[at].listener == CINEANIPLEX_GIVEN_HERE) {
    // (given the embedder's listener here already: the one it is setting now, so it is told
    // yes, and from now on it is the embedder's own)
    cineaniplex_pointers[at].listener = CINEANIPLEX_EMBEDDERS;
    result = 0;
  } else {
    result = tv.add_listener(pointer, implementation, data);
    if (result == 0 && at >= 0) cineaniplex_pointers[at].listener = CINEANIPLEX_EMBEDDERS;
  }
  if (result == 0 && cineaniplex_pointer_listener == NULL) {
    cineaniplex_pointer_listener = implementation;
    cineaniplex_pointer_data = data;
    cineaniplex_pointer_version = cineaniplex_version(pointer);
  }
  cineaniplex_listen_to_every_pointer();
  pthread_mutex_unlock(&cineaniplex_lock);
  return result;
}

// A listener is set on [proxy]. For a wl_registry this library's two functions go in its
// place and call the real ones, with the same data, after taking note; a pointer's listener is
// noted for the pointers of the other seats. Anything else is passed straight on.
EXPORT int wl_proxy_add_listener(struct wl_proxy *proxy, cineaniplex_listener *implementation, void *data) {
  pthread_once(&cineaniplex_looked, cineaniplex_look);
  if (tv.add_listener == NULL) return -1;
  if (implementation != NULL && cineaniplex_is(proxy, "wl_pointer")) return cineaniplex_pointer_listened(proxy, implementation, data);
  if (implementation == NULL || !cineaniplex_is_registry(proxy)) return tv.add_listener(proxy, implementation, data);

  // (the lock is held across the two steps: an offer that arrives in between, on another
  // thread, waits for it and finds whose list this is)
  pthread_mutex_lock(&cineaniplex_lock);
  struct cineaniplex_registry *r = cineaniplex_find(proxy);
  if (r == NULL) r = cineaniplex_find(NULL);
  if (r == NULL) {
    // (no room to keep another list: it is listened to as it would be without this library)
    pthread_mutex_unlock(&cineaniplex_lock);
    return tv.add_listener(proxy, implementation, data);
  }
  const int result = tv.add_listener(proxy, cineaniplex_registry_listener, data);
  if (result == 0) {
    // (a registry at an address seen before is a new one in a freed one's place; one that
    // was refused a second listener keeps its first, and its list)
    r->registry = proxy;
    r->listener = implementation;
    r->count = 0;
  }
  pthread_mutex_unlock(&cineaniplex_lock);
  return result;
}

// Sends request [opcode] on [proxy]. With [interface] the request makes a new object of that
// kind, of that [version], which is returned; with the destroy flag the proxy is let go
// afterwards.
EXPORT struct wl_proxy *wl_proxy_marshal_flags(struct wl_proxy *proxy, uint32_t opcode,
                                                const struct wl_interface *interface,
                                                uint32_t version, uint32_t flags, ...) {
  union wl_argument args[CINEANIPLEX_MAX_ARGS];
  const struct wl_interface *own = ((const struct wl_object *)proxy)->interface;
  // wl_pointer.set_cursor is never sent: on webOS it stops the pointer's input for good (Kodi's
  // webOS port found it, and leaves its SetCursor empty for it), and the Magic Remote's cursor
  // is the TV's own anyway. An embedder sets one each time the pointer moves onto something
  // that changes its shape, so the remote's pointer would go dead at the first button.
  if (opcode == CINEANIPLEX_POINTER_SET_CURSOR && own->name != NULL && strcmp(own->name, "wl_pointer") == 0) {
    static int said;
    if (!said) {
      said = 1;
      fprintf(stderr, "[cineaniplex] wl_pointer.set_cursor left unsent (it breaks the pointer on webOS)\n");
    }
    return NULL;
  }
  const char *signature = own->methods[opcode].signature;
  int count = 0;
  va_list ap;
  va_start(ap, flags);
  // The arguments, by the request's signature (a letter each; "?" and digits say other things
  // about the one that follows them). As libwayland's own wl_argument_from_va_list reads them.
  for (const char *c = signature; *c != '\0' && count < CINEANIPLEX_MAX_ARGS; c++) {
    switch (*c) {
      case 'i':
        args[count++].i = va_arg(ap, int32_t);
        break;
      case 'u':
        args[count++].u = va_arg(ap, uint32_t);
        break;
      case 'f':
        args[count++].f = va_arg(ap, int32_t);
        break;
      case 's':
        args[count++].s = va_arg(ap, const char *);
        break;
      case 'o':
      case 'n':
        args[count++].o = va_arg(ap, struct wl_object *);
        break;
      case 'a':
        args[count++].a = va_arg(ap, struct wl_array *);
        break;
      case 'h':
        args[count++].h = va_arg(ap, int32_t);
        break;
      default:
        break;
    }
  }
  va_end(ap);

  // wl_registry.bind(name, interface, version, new id): no higher than the compositor has.
  if (interface != NULL && opcode == CINEANIPLEX_REGISTRY_BIND && strcmp(signature, "usun") == 0 && cineaniplex_is_registry(proxy)) {
    const uint32_t offered = cineaniplex_offered(proxy, args[0].u);
    if (offered != 0 && offered < version) {
      fprintf(stderr, "[cineaniplex] %s: this TV's compositor has version %u of it, the app asked for %u and is given %u\n",
              interface->name != NULL ? interface->name : "?", offered, version, offered);
      version = offered;
      args[2].u = offered;
    }
  }

  pthread_once(&cineaniplex_looked, cineaniplex_look);
  // (wl_seat.get_pointer: a pointer on a seat, noted for the Magic Remote, see the top)
  const int pointer = interface != NULL && opcode == 0 && own->name != NULL && strcmp(own->name, "wl_seat") == 0;
  struct wl_proxy *made = NULL;
  if (tv.array_flags != NULL) {
    made = tv.array_flags(proxy, opcode, interface, version, flags, args);
  } else {
    if (interface != NULL) {
      if (tv.array_constructor != NULL) made = tv.array_constructor(proxy, opcode, args, interface, version);
    } else if (tv.array != NULL) {
      tv.array(proxy, opcode, args);
    }
    if ((flags & CINEANIPLEX_MARSHAL_FLAG_DESTROY) != 0 && tv.destroy != NULL) tv.destroy(proxy);
  }
  if (pointer && made != NULL) cineaniplex_note_pointer(made);
  return made;
}
