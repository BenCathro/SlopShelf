// The app's code is in one shared library. Each tool starts it through its own copy of this tiny program,
// because Activity Monitor names a program after its file.
extern void slopshelf_main(void);
int main(void) { slopshelf_main(); return 0; }
