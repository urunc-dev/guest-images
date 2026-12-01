/*
 * Print "Hello world". urunc's tests run it to check that a rumprun
 * unikernel boots and its output reaches the container's log.
 */
#include <stdio.h>

int main(void)
{
	printf("Hello world\n");
	return 0;
}
