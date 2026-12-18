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
 * __vmx_vcpu_run - Make the transition into the VMX non-root mode.
 * [rdi] @vmx:	struct vcpu_vmx*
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
	pushq %rbp
	movq  %rsp, %rbp

	pushq %r15
	pushq %r14
	pushq %r13
	pushq %r12
	pushq %rbx

	/* Save @vmx for SPEC_CTRL handling */
	pushq %rdi

	/* Save @flags (used for VMLAUNCH vs. VMRESUME and mitigations). */
	pushq %rsi

	/* *rsp=rsi, so it is used to pass flags as a pointer to vmx_update_host_rsp. */
	leaq (%rsp), %rsi
	call vmx_update_host_rsp

	/* Reload @vmx, %RDI may be modified by vmx_update_host_rsp().  */
	movq 8(%rsp), %rdi


	/*
	 * Load guest registers. Don't clobber flags. Intentionally 
	 * omit %rsp as it is context-switched by the hardware.
	 * The value of `i` is dependent on the position of the 
	 * register in the vcpu_vmx->vcpu_arch_regs array. They can 
	 * be identified by VCPU_REGS_* enums in kvm_host.h.
	 *
	 * It is effectively vcpu_vmx->vcpu.arch.regs[i].
	 */
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %rax
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %rcx
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %rdx
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %rbx
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %rbp
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %rsi
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r8
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r9
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r10
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r11
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r12
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r13
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r14
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %r15
	movq (vcpu_arch_regs_offs + (i * 8))(%rdi), %rdi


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


	.type  vmx_vmexit, @notype
	.globl vmx_vmexit
	.balign 16
vmx_vmexit:

	/* Temporarily save guest's RDI on the kernel stack for the vmm. */
	pushq %rdi

	/* Reload @vmx to RDI. */
	movq 16(%rsp), %rdi

	/*
	 * Save all guest registers, including RDI from the stack. 
	 * Intentionally * omit %rsp as it is context-switched by 
	 * the hardware.
	 */
	movq %rax, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %rcx, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %rdx, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %rbx, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %rbp, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %rsi, (vcpu_arch_regs_offs + (i * 8))(%rdi)

	# restored from stack
	popq (vcpu_arch_regs_offs + (i * 8))(%rdi)

	movq %r8,  (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %r9,  (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %r10, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %r11, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %r12, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %r13, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %r14, (vcpu_arch_regs_offs + (i * 8))(%rdi)
	movq %r15, (vcpu_arch_regs_offs + (i * 8))(%rdi)

	/* Clear return value to indicate a successful VM-Exit. */
	xorl %ebx, %ebx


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
	movq %rbx, %rax

	/* Unwind the stack */

	/* Pop our saved arguments from the stack */
	popq %rbx    # remove %rsi (flags)
	popq %rbx    # remove %rdi (vcpu_vmx)

	/* ... and then the callee-save registers */
	popq %rbx    # the actual %rbx
	popq %r12
	popq %r13
	popq %r14
	popq %r15
	popq %rbp
	ret

.Lfixup:
	cmpb $0, _ASM_RIP(virt_rebooting)
	jne .Lvmfail
	ud2

.Lvmfail:
	/* VM-Fail: set return value to 1 */
	movq $1, %rbx
	jmp .Lclear_regs

SYM_FUNC_END(__vmx_vcpu_run)
