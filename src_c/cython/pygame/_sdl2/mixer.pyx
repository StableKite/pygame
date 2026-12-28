# cython: freethreading_compatible=True
from pygame._sdl2.sdl2 import error
import atexit
from threading import Lock, local
import traceback

#https://www.libsdl.org/projects/SDL_mixer/docs/SDL_mixer.html#SEC79

# void (*mix_func)(void *udata, Uint8 *stream, int len),
# // make a passthru processor function that does nothing...
# void noEffect(void *udata, Uint8 *stream, int len)
# {
#     // you could work with stream here...
# }
# ...
# // register noEffect as a postmix processor
# Mix_SetPostMix(noEffect, NULL);


_postmix_lock = Lock()
_postmix_context = local()


cdef void recording_cb(void* userdata, Uint8* stream, int len) noexcept nogil:
    """Run the Python callback on the SDL audio thread."""
    cdef Uint8[:] samples
    with gil:
        previous_callback = getattr(_postmix_context, "active", False)
        _postmix_context.active = True
        try:
            samples = <Uint8[:len]> stream
            (<_PostMix>userdata)._callback(<object>userdata, samples)
        except Exception:
            traceback.print_exc()
        finally:
            _postmix_context.active = previous_callback


cdef class _PostMix:
    def __init__(self, callback):
        self._callback = callback
        self.userdata = <void*>self
        self.callback = <mixcallback>recording_cb

    @property
    def callback(self):
        """ called in the sound thread with (audiodevice, memoryview)
        """
        return self._callback


_postmix = None


cpdef set_post_mix(mix_func):
    """Register a processor for the SDL mixer output, or detach it with None.

    The samples view is valid for the duration of the audio callback.
    Change the processor from a control thread.
    """
    global _postmix
    cdef _PostMix previous
    cdef _PostMix replacement = None
    cdef mixcallback callback = NULL
    cdef void *userdata = NULL

    if getattr(_postmix_context, "active", False):
        raise RuntimeError("The post-mix callback cannot change its own registration")
    if mix_func is not None:
        replacement = _PostMix(mix_func)
        callback = replacement.callback
        userdata = replacement.userdata

    with _postmix_lock:
        previous = _postmix
        # SDL waits for any active callback before switching its userdata.
        # Both owners stay alive across that wait on free-threaded builds.
        with nogil:
            Mix_SetPostMix(callback, userdata)
        _postmix = replacement


atexit.register(set_post_mix, None)
