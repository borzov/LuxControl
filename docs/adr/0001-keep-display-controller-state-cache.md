# Keep the display controller state cache

`PublicDisplayController` still rediscovers displays on each write and keeps its own state dictionary. A write that cannot change brightness now fails instead of storing a value the hardware did not accept. Removing the cache, or skipping discovery on the write path, would change which brightness survives a failed hardware read and a `CGDirectDisplayID` change. Those paths stay covered by the controller's stable-key test and by `BrightnessModel`'s revision tests. Gesture policy lives in `MenuSession`, not in this cache.
