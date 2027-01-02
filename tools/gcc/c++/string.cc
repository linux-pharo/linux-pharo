// The one template that libc++'s headers expect to find in the library:
// strings of char.
#include <string>

template class std::basic_string<char>;
