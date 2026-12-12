/* SPDX-License-Identifier: GPL-2.0 */
#include <linux/linkage.h>
#include <asm/asm.h>
#include <asm/bitsperlong.h>
#include <asm/nospec-branch.h>
#include <asm/percpu.h>
#include <asm/segment.h>
#include "kvm-asm-offsets.h"
#include "vmenter.h"

.section .noinstr.text, "ax"

/**
 * __vmx_vcpu_run - Run a vCPU via a transition to VMX guest mode
 * [rdi] @vmx:	struct vcpu_vmx *
 * [rsi] @flags:
 *	KVM_ENTER_VMRESUME:	use VMRESUME instead of VMLAUNCH
 *	KVM_ENTER_SAVE_SPEC_CTRL: save guest SPEC_CTRL into vmx->spec_ctrl
 *	KVM_ENTER_CLEAR_CPU_BUFFERS_FOR_MMIO: vCPU can access host MMIO
 *
 * Returns:
 *	0 on VM-Exit,
 *  1 on VM-Fail
 */
	.globl __vmx_vcpu_run
	.balign 16
__vmx_vcpu_run:
	push %rbp
	mov  %rsp, %rbp

	push %r15
	push %r14
	push %r13
	push %r12
	push %rbx

	/* Save @vmx for SPEC_CTRL handling */
	push %rdi

	/* Save @flags (used for VMLAUNCH vs. VMRESUME and mitigations). */
	push %rsi

	/* *rsp=rsi, so it is used to pass flags as a pointer to vmx_update_host_rsp. */
	lea (%rsp), %rsi
	call vmx_update_host_rsp

	/* Reload @vmx, %RDI may be modified by vmx_update_host_rsp().  */
	mov 8(%rsp), %rdi


	/*
	 * Load guest registers. Don't clobber flags. Intentionally 
	 * omit %rsp as it is context-switched by the hardware.
	 * The value of `i` is dependent on the position of the 
	 * register in the vcpu_vmx->vcpu_arch_regs array.
	 */
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %rax
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %rcx
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %rdx
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %rbx
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %rbp
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %rsi
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r8
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r9
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r10
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r11
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r12
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r13
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r14
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %r15
	mov (vcpu_arch_regs_offs + (i * 8))(%rdi), %rdi


	/* Check @flags to see if VMLAUNCH or VMRESUME is needed. */
	testl $KVM_ENTER_VMRESUME, (%rsp)
	jz .Lvmlaunch

/*
 * If VMRESUME/VMLAUNCH and the corresponding vmexit succeed, 
 * execution resumes at the 'vmx_vmexit' with the help of VMCS.
 */
.Lvmresume:
	vmresume
	jmp .Lvmfail

.Lvmlaunch:
	vmlaunch
	jmp .Lvmfail


	.type vmx_vmexit STT_NOTYPE
	.globl vmx_vmexit
	.balign 16
vmx_vmexit:

	/* Temporarily save guest's RDI on the kernel stack for the vmm. */
	push %rdi

	/* Reload @vmx to RDI. */
	mov 16(%rsp), %rdi

	/*
	 * Save all guest registers, including RDI from the stack. 
	 * Intentionally * omit %rsp as it is context-switched by 
	 * the hardware.
	 */
	mov %rax, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %rcx, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %rdx, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %rbx, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %rbp, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %rsi, (vcpu_arch_regs_offs + (i * 8))(%rdi)

	# restored from stack
	pop (vcpu_arch_regs_offs + (i * 8))(%rdi)

	mov %r8,  (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %r9,  (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %r10, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %r11, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %r12, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %r13, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %r14, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	mov %r15, (vcpu_arch_regs_offs + (i * 8))(%rdi)

	/* Clear return value to indicate a successful VM-Exit. */
	xor %ebx, %ebx


.Lclear_regs:
	/*
	 * Clear all general purpose registers except RSP and RBX to prevent
	 * speculative use of the guest's values, even those that are reloaded
	 * via the stack.  In theory, an L1 cache miss when restoring registers
	 * could lead to speculative execution with the guest's values.
	 * Zeroing XORs are dirt cheap, i.e. the extra paranoia is essentially
	 * free.  RSP and RBX are exempt as RSP is restored by hardware during
	 * VM-Exit and RBX is explicitly loaded with 0 or 1 to hold the return
	 * value.
	 */
	xorl %eax, %eax
	xorl %ecx, %ecx 
	xorl %edx, %edx 
	xorl %ebp, %ebp 
	xorl %esi, %esi 
	xorl %edi, %edi

	xorl %r8d,  %r8d 
	xorl %r9d,  %r9d 
	xorl %r10d, %r10d 
	xorl %r11d, %r11d 
	xorl %r12d, %r12d 
	xorl %r13d, %r13d 
	xorl %r14d, %r14d 
	xorl %r15d, %r15d

	/* Put return value in AX */
	mov %rbx, %rax

	/* Unwind the stack */

	/* Pop our saved arguments from the stack */
	pop %rbx    # remove %rsi (flags)
	pop %rbx    # remove %rdi (vcpu_vmx)

	/* ... and then the callee-save registers */
	pop %rbx    # the actual %rbx
	pop %r12
	pop %r13
	pop %r14
	pop %r15
	pop %rbp
	RET

.Lfixup:
	cmpb $0, _ASM_RIP(virt_rebooting)
	jne .Lvmfail
	ud2

.Lvmfail:
	/* VM-Fail: set return value to 1 */
	mov $1, %rbx
	jmp .Lclear_regs

SYM_FUNC_END(__vmx_vcpu_run)
