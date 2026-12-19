#include <linux/kvm.h>
#include <stdio.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

#define  GUEST_MEM_SIZE  (1 << 20)  // 1MiB

static const
unsigned char guest_code[] = { 0xf4 };  /* 0xf4 is the HALT opcode. */

int main(void){
  int dev_kvm_fd, vm_fd, vcpu_fd;
  void* guest_mem;

  struct kvm_userspace_memory_region guest_code_region;
  struct kvm_run* kvm_run;

  struct kvm_regs  regs;
  struct kvm_sregs sregs;


  /* [STEP 1]: Open the /dev/kvm device to access the kvm driver. */
  dev_kvm_fd = open("/dev/kvm", O_RDWR | O_CLOEXEC);
  if (!dev_kvm_fd){
    perror("open /dev/kvm");
    return 1;
  }

  /* [STEP 2]: Verify the KVM API version. */
  int api_version;
  api_version = ioctl(dev_kvm_fd, KVM_GET_API_VERSION, 0);

  if (api_version < 0){
    perror("KVM_GET_API_VERSION");
    return 1;
  }

  if (api_version != KVM_API_VERSION){
    fprintf(
      stderr,
      "Expected %d, Got %d",
      KVM_API_VERSION, api_version
    );
    return 1;
  }

  /* [STEP 3]: Create a VM file descriptor. */
  vm_fd = ioctl(dev_kvm_fd, KVM_CREATE_VM, 0);
  if (vm_fd < 0){
    perror("KVM_CREATE_VM");
    return 1;
  }

  struct kvm_enable_cap cap = {
    .cap  = KVM_CAP_X86_DISABLE_EXITS,
    .args = { KVM_X86_DISABLE_EXITS_HLT },
  };
  if (ioctl(vm_fd, KVM_ENABLE_CAP, &cap) < 0){
    perror("KVM_ENABLE_CAP");
    return 1;
  }

  /* [STEP 4]: Create a vCPU file descriptor. */
  vcpu_fd = ioctl(vm_fd, KVM_CREATE_VCPU, 0);
  if (vcpu_fd < 0){
    perror("KVM_CREATE_VCPU");
    return 1;
  }

  /* 
   * [STEP 5]: Reserve a memory region for the guest code 
   *  and notify KVM about it.
   */
  guest_mem = mmap(
    NULL,
    GUEST_MEM_SIZE,
    PROT_READ | PROT_WRITE,
    MAP_PRIVATE | MAP_ANONYMOUS,
    -1, 0
  );

  guest_code_region.slot            = 0;
  guest_code_region.memory_size     = GUEST_MEM_SIZE;
  guest_code_region.userspace_addr  = (uint64_t)(guest_mem);
  guest_code_region.guest_phys_addr = 0;
  guest_code_region.flags           = 0;

  if (ioctl(vm_fd, KVM_SET_USER_MEMORY_REGION, &guest_code_region) < 0){
    perror("KVM_SET_USER_MEMORY_REGION");
    return 1;
  }

  /* [STEP 6]: Populate the guest memory with instructions. */
  memcpy(guest_mem, guest_code, sizeof(guest_code));

  /* [STEP 7]: Map kvm_run in userspace. */
  int size = ioctl(dev_kvm_fd, KVM_GET_VCPU_MMAP_SIZE, 0);
  if (size < 0){
    perror("KVM_GET_VCPU_MMAP_SIZE");
    return 1;
  }

  kvm_run = mmap(
    NULL, size,
    PROT_READ | PROT_WRITE,
    MAP_SHARED,
    vcpu_fd, 0
  );
  if (kvm_run == MAP_FAILED){
    perror("mmap KVM_GET_VCPU_MMAP_SIZE");
    return 1;
  }

  /*
   * [STEP 8]: Set the general-purpose registers and notify
   *  KVM about it.
   */
  memset(&regs, 0, sizeof(regs));
  regs.rip = 0;
  regs.rflags = 0x2;

  if (ioctl(vcpu_fd, KVM_SET_REGS, &regs) < 0){
    perror("KVM_SET_REGS");
    return 1;
  }

  /* 
   * [STEP 9]: Set the special register and notify KVM
   *  about it.
   */
  if (ioctl(vcpu_fd, KVM_GET_SREGS, &sregs) < 0){
    perror("KVM_GET_SREGS");
    return 1;
  }
  sregs.cs.base = 0;
  sregs.cs.selector = 0;

  if (ioctl(vcpu_fd, KVM_SET_SREGS, &sregs) < 0){
    perror("KVM_SET_SREGS");
    return 1;
  }

  /* [STEP 10]: Run the vCPU. */
  printf("Starting the VM....\n");
  if (ioctl(vcpu_fd, KVM_RUN, 0) < 0){
    perror("KVM_RUN");
    return 1;
  }

  printf("VM Exited....\n");
  printf("Expected Exit Reason %d , Actual Exit Reason: %d\n", KVM_EXIT_HLT, kvm_run->exit_reason);

  switch (kvm_run->exit_reason){
    case KVM_EXIT_HLT:
      printf("GUEST CODE executed the HALT instruction.\n");
      break;

    default:
      fprintf(
        stderr, 
        "Expected error code %d, got %d\n", 
        KVM_EXIT_HLT, kvm_run->exit_reason
      );
  }

  close(vcpu_fd);
  close(vm_fd);
  close(dev_kvm_fd);

  munmap(kvm_run, size);
  munmap(guest_mem, GUEST_MEM_SIZE);
}
