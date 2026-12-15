# some help variables to get around makefile syntax
empty=
space=$(empty) $(empty)
comma=,

KVERS=$(shell uname -r)
ARCH_LIB=$(dir $(shell ldd /bin/sh | grep "libc.so." | grep -o '/lib[^[:space:]]*'))
MODDIR=/lib/modules/$(KVERS)/

SHELL=/bin/bash
PATH:=$(PATH):/sbin:/usr/sbin
RAMDISK=$(RAMDISK_DESTDIR)ramdisk$(RAMDISK_EXTRAS)-$(KVERS)
ifndef RD_DIR
  RD_DIR:=$(shell mktemp -d /tmp/ramdisk.XXXXXX)
  REMOVE_RD_DIR=1
endif
export RD_DIR

RD_TMPL=ramdisk.template
RD_FILES=$(shell find $(RD_TMPL) -not -type l)

findprog=$(shell find {/usr,}/{s,}bin -maxdepth 1 \( -false $(foreach name,$(1),-or -name "$(name)") \))
findmod_file=$(basename $(basename $(notdir $(shell find $(MODDIR) \( -false $(foreach name,$(1),-or -name "$(subst -,[-_],$(name)).ko*") \)))))
findmod_alias=$(call findmod_file,$(shell awk '/^alias ($(subst $(space),|,$(1))) /{print $$3}' $(MODDIR)modules.alias | tr _ -))
findmod=$(call findmod_file,$(1)) $(call findmod_alias,$(1))

ISO=cdrom.iso
ISO_LABEL=Linux Live
ISO_DIR=$(patsubst %.iso,%.d,$(ISO))
ISO_TMPL=cdrom.template
ISO_FILES=$(shell find $(ISO_TMPL) -not -type l)

SFS_PARTS=base kernel mods
SFS_DIR=netinstall/nfs

LAST_FS=64M

SFS_EXCLUDE=root/.ssh/authorized_keys etc/ssh/ssh_host_dsa_key etc/ssh/ssh_host_dsa_key.pub

MKISOFS=genisoimage -r -jcharset UTF-8


MODS_RUNNING=$(shell grep -v '^[^ ]* [^ ]* 0 ' /proc/modules | cut -f1 -d" " | grep -vE "^(snd|xt|nf|ipt|iptable|ip6|ip6t|ip6table)_")

NET_DISABLED_WIFI=wireless/ wlan
NET_DISABLED_PPP=ppp
NET_DISABLED=arcnet/ appletalk/ tokenring/ wan/ pcmcia/ hamradio/ irda/ $(NET_DISABLED_PPP) $(NET_DISABLED_WIFI)

NIC_DRV=$(basename $(basename $(notdir $(shell find $(MODDIR)/kernel/drivers/net -name '*.ko*' $(patsubst %,-not -path '*/%*',$(NET_DISABLED))))))
NETDRV=$(NIC_DRV) $(call findmod,cifs nfs md4 hmac des_generic ecb arc4 nbd cmac)

USBHID_MODS=$(call findmod,uhci-hcd ehci-hcd ohci-hcd usbhid hid-generic)
USBMODS=$(USBHID_MODS) $(call findmod,sd-mod usb-storage) $(notdir $(shell find $(MODDIR)/kernel/drivers/usb/{storage,host} -name "*.ko*"))
DISKDRV=$(basename $(basename $(notdir $(shell find $(MODDIR)/kernel/drivers \( -path "$(MODDIR)/kernel/drivers/mmc/*" -o -path "$(MODDIR)/kernel/drivers/memstick/*" -o -path "$(MODDIR)/kernel/drivers/ata/*" -o -path "$(MODDIR)/kernel/drivers/scsi/*" -o -path "$(MODDIR)/kernel/drivers/ide/*" \) -name '*.ko*')))) $(call findmod,cciss mptspi mptsas mmc_block nvme memstick sdhci_pci virtio_blk virtio_pci loop)

CRYPTOMODS=dm-crypt $(basename $(basename $(notdir $(shell find $(MODDIR)/kernel -name "cbc.ko*" $(patsubst %,-or -name '%*.ko*',aes sha arc4 xts)))))
CRYPTOPROGS=cryptsetup

FSMODS=$(call findmod,ext2 ext3 ext4 xfs ntfs ntfs3 exfat vfat reiserfs btrfs isofs crc32 crc16 crc32c)
OTHERMODS=$(call findmod,aufs squashfs overlay)

VIDEOMODS=$(call findmod,i915)
VIDEOPROGS=$(call findprog,vbetool)

FUSEPROGS=/sbin/mount.fuse
FUSEMODS=fuse

NTFSPROGS=$(call findprog,ntfs* scrounge-ntfs)

UDEVPROGS=$(call findprog,udevd udevadm) $(shell find /lib/systemd/ -maxdepth 1 -name systemd-udevd -perm /1) $(shell find $$(dpkg -L udev | grep '^/lib/udev/[^/]*$$') -maxdepth 0 -type f -perm /1)
UDEVFILES=$(shell dpkg -L udev dmsetup lvm2 | grep -E '/lib/udev/(keymaps|(hwdb|rules).d)/') $(shell find /lib/udev/ -name hwdb.bin)

NETPROGS=$(wildcard /lib/libnss_dns.so.* /lib/libnss_files.so.* $(ARCH_LIB)/libnss_files.so.* $(ARCH_LIB)/libnss_dns.so.*) $(call findprog,telnet udp-[rs]e*er *mount.cifs socat xnbd-client)

WIFIMODS=$(basename $(basename $(notdir $(shell find $(MODDIR)/kernel/drivers/net/wireless -name '*.ko*'))))
WIFIPROGS=iwlist iwconfig

DISKMODS=$(DISKDRV) $(call findmod,nls-cp437 nls-iso8859-1 nls-ascii nls-utf8 cdrom i2c-i801)
MODS=$(DISKMODS) $(FSMODS) $(OTHERMODS) $(USBMODS) $(VIDEOMODS)
NORMMODS=yenta_socket $(CRYPTOMODS)

MINPROGS=modprobe /usr/lib/klibc/bin/* $(wildcard /lib/libnss_files.so.* $(ARCH_LIB)/libnss_files.so.*) /sbin/{dmsetup,blkid} $(UDEVPROGS)
NORMPROGS=rmmod halt busybox losetup $(call findprog,fdisk lspci lvm kexec) $(CRYPTOPROGS) $(VIDEOPROGS)

TPM_PROGS=tcsd
TPM_MODS=$(basename $(basename $(shell find $(MODDIR) -name "tpm*.ko*")))

PKCS11_PROGS=$(call findprog,openssl pcscd pkcs15-tool ifdhandler openct-control opensc-tool) /usr/lib/opensc-pkcs11.so /usr/lib/ssl/engines/engine_pkcs11.so $(shell find /usr/lib/pcsc/drivers -name "*.so") $(shell awk '/^LIBPATH/{print $$2}' /etc/reader.conf.d/*)
PKCS11_FILES=/etc/opensc/opensc.conf  /etc/openct.conf $(wildcard /etc/reader.conf.d/*) $(shell find /usr/lib/pcsc/drivers -type f -not -name "*.so")

PKCS15_PROGS=$(call findprog,pkcs15-tool pcscd) $(shell find /usr/lib/pcsc/drivers -name "*.so*") $(shell /sbin/ldconfig -p | grep -o '/[^[:space:]]*/libpcsclite.so.1' | head -1) $(shell /sbin/ldconfig -p | grep -o '/[^[:space:]]*/libgcc_s.so.1' | head -1)
PKCS15_FILES=$(shell find /usr/lib/pcsc/drivers -not -name "*.so*" -not -type d)

MODFILES=$(shell find "$(MODDIR)" -name "modules.builtin" -o -name "modules.order")
9P_MODS=9p $(call findmod,9pnet_virtio virtio_pci virtio_mmio virtio_balloon virtio_net)

RELAXMODS=fuse cdrom ehci-hcd loop ohci-hcd uhci-hcd aufs ext2 ext3 ext4 sd-mod yenta_socket reiserfs sdhci_pci rtsx_pci_sdmmc

DATAFILES=$(MODFILES) $(UDEVFILES)

ifeq ($(MODS),dep)
MODS=$(MODS_RUNNING)
endif

ifeq ($(TGT),vmware)
NIC_DRV=pcnet32
endif

ifeq ($(TGT),usb)
DISKDRV=
FSMODS=isofs squashfs vfat
endif

ifeq ($(TGT),nfsroot)
FSMODS=
DISKMODS=
UDEVPROGS=
UDEVFILES=
NETPROGS=
NETDRV=$(NIC_DRV) nfs
USBMODS=$(USBHID_MODS)
MIN=1
NET=1
RAMDISK_EXTRAS?=_nfs
endif

ifdef SSH_PUBKEY
DROPBEAR=1
endif

ifdef DROPBEAR
NET=1
PROGS+=dropbear
endif

# CKSUM_SIG: add ssh-keygen needed to verify the ed25519 signature of
# SHA256SUMS given with the cksum_pkey= kernel command line parameter
ifdef CKSUM_SIG
PROGS+=ssh-keygen
endif

ifdef NTFS
PROGS+=$(NTFSPROGS) 
FUSE=1
endif

ifdef FUSE
MODS+=$(FUSEMODS) 
PROGS+=$(FUSEPROGS)
endif

ifdef 9P
MODS+=$(9P_MODS)
endif

ifdef WIFI
PROGS+=wpa_supplicant
NET_DISABLED_WIFI=
NET=1
RAMDISK_EXTRAS?=_wifi
endif

TEST_IMG:=test.img
TEST_PFLASH:=test.ovmf.fd
TEST_ROOT_SFS:=00-root.sfs
TEST_CONFIG_SFS:=15-config.sfs
TEST_EXTRA_SFS:=50-extras.sfs
TEST_RW_IMG:=pstrg.img
TEST_STAGE:=test.stage
OVMF_FD?=/usr/share/qemu/OVMF.fd
# ed25519 key used by "make test CKSUM_SIG=1" to sign the SHA256SUMS of the
# test image, so that the cksum_pkey= boot parameter can be tested
TEST_CKSUM_KEY?=$(CURDIR)/test-cksum.key
ifdef CKSUM_SIG
TEST_CKSUM_APPEND=cksum_pkey=$(shell awk '{print $$1"_"$$2}' $(TEST_CKSUM_KEY).pub)
endif

TEST_STORAGE_DEV?=mem
## alt1: use fs image as file on /live partition for persitant storage
# TEST_STORAGE_DEV=:$(TEST_RW_IMG)
## alt2: use separate block device for persitant storage
# TEST_STORAGE_DEV=/dev/vdb
KVM_ROOT?=/dev/vda1:*.sfs+:extras/*.sfs+$(TEST_STORAGE_DEV)
KVM_APPEND=root=$(KVM_ROOT) quiet console=ttyS0 panic=-1 debug
KVM_OPTS=-nographic -m 512 -no-reboot

ifdef KVM_ROOT_SMB
KVM_ROOT=smb://%@$(KVM_ROOT_SMB)/*.sfs+:$(lastword $(subst :, ,$(KVM_ROOT_SMB)))/\$$arch/*kernel-\$$kver.sfs+mem
KVM_APPEND+= systemd.unit=multi-user.target ip=dhcp
NET=1
endif

ifdef NET
PROGS+=$(NETPROGS)
MODS+=$(NETDRV) 
FSMODS+=nfs
RAMDISK_EXTRAS?=_net
endif

ifdef TPM
PROGS+=$(TPM_PROGS)
MODS+=$(TPM_MODS)
endif

ifdef PKCS11
PROGS+=$(PKCS11_PROGS)
DATAFILES+=$(PKCS11_FILES)
endif

ifdef PKCS15
PROGS+=$(PKCS15_PROGS)
DATAFILES+=$(PKCS15_FILES)
endif

PROGS+=$(MINPROGS)

ifdef MODS_PRELOAD
MODS+=$(MODS_PRELOAD)
endif

ifdef USWSUSP
PROGS+=/usr/lib/uswsusp/resume
DATAFILES+=/etc/uswsusp.conf
endif

ifndef MIN
PROGS+=$(NORMPROGS)
MODS+=$(NORMMODS)
DATAFILES+=/usr/share/terminfo/l/linux /usr/share/misc/pci.ids
endif

ifdef INST
PROGS+=cdebootstrap mkfs.ext4
DATAFILES+=/usr/share/keyrings/debian-archive-keyring.gpg
DATADIRS+=/usr/share/cdebootstrap
endif

ifdef EXTRA
EXTRAPROGS+=halt /sbin/{fsck,mkfs.}* $(call findprog,cfdisk hexedit less strace xfs_repair partimage grub hd parted cdebootstrap testdisk photorec ms-sys wlanconfig mksquashfs) lsmod pcimodules gzip objdump $(NTFSPROGS) ldconfig mount $(NETPROGS)
EXTRAMODS+=$(NETDRV)
DATADIRS+=/usr/lib/grub /usr/share/cdebootstrap
endif

DATAFILES+=$(EXTRA_DATAFILES)
PROGS+=$(EXTRAPROGS)
MODS+=$(EXTRAMODS)

# function list starts at word 57
BBHELP=$(shell busybox --help)
BBFUNC=$(subst $(comma),,$(wordlist 57,$(words $(BBHELP)),$(BBHELP)))

.PHONY:	all ramdisk clean test nfsroot dbg

all:	ramdisk

ramdisk:	$(RAMDISK)
	test -z $(REMOVE_RD_DIR) || $(RM) -r $(RD_DIR)

clean:
	$(RM) -r $(RD_DIR) $(RAMDISK) $(ISO)

mrproper: clean
	$(RM) -r $(ISO_DIR)

test:	$(RAMDISK) $(TEST_IMG) $(TEST_PFLASH)
	test -z $(REMOVE_RD_DIR) || $(RM) -r $(RD_DIR)
	# should finish in 3-4 minutes
	kvm -kernel /boot/vmlinuz-$(KVERS) -initrd $(RAMDISK) -drive if=virtio,file=$(TEST_IMG) -drive if=virtio,file=$(TEST_RW_IMG) -drive if=pflash,file=$(TEST_PFLASH) -append "$(KVM_APPEND) $(TEST_CKSUM_APPEND)" $(KVM_OPTS)

$(TEST_ROOT_SFS): ramdisk.template/test-root.inittab
	rm -rf $(TEST_STAGE) && mkdir -p $(TEST_STAGE)/etc
	cat $< >$(TEST_STAGE)/etc/inittab
	mksquashfs $(TEST_STAGE) $@ -noappend -p "bin d 0755 0 0" -p "bin/busybox f 0755 0 0 cat $$(which busybox)" -p "bin/sh s 0755 0 0 busybox" -p "bin/printf s 0755 0 0 busybox" -p "bin/poweroff s 0755 0 0 busybox" -p "sbin d 0755 0 0" -p "sbin/init s 0755 0 0 ../bin/busybox" -p "usr s 0755 0 0 ."

$(TEST_CONFIG_SFS): ramdisk.template/test-config.inittab
	rm -rf $(TEST_STAGE) && mkdir -p $(TEST_STAGE)/etc
	cat $< >$(TEST_STAGE)/etc/inittab
	mksquashfs $(TEST_STAGE) $@ -noappend

$(TEST_EXTRA_SFS):
	mksquashfs - $@ -p "/ d 0755 0 0" -p "opt d 0755 0 0" -p "opt/app01 d 0755 0 0" -p "opt/app01/README f 0644 0 0 echo app01 from $(TEST_EXTRA_SFS)"

$(TEST_RW_IMG):
	truncate -s 32M $@
	mkfs.ext4 $@

$(TEST_CKSUM_KEY):
	ssh-keygen -t ed25519 -N "" -q -f $@

$(TEST_IMG): $(TEST_ROOT_SFS) $(TEST_CONFIG_SFS) $(TEST_EXTRA_SFS) $(TEST_RW_IMG) $(if $(CKSUM_SIG),$(TEST_CKSUM_KEY),)
	dd if=/dev/zero of=$@ bs=1024k seek=128 count=0
	mformat -i $@ -F ::
	mcopy -i $@ $(TEST_ROOT_SFS) $(TEST_CONFIG_SFS) $(TEST_RW_IMG) ::
	mmd -i $@ ::extras
	mcopy -i $@ $(TEST_EXTRA_SFS) ::extras/
	# add SHA256SUMS with checksums of used .sfs files to verify them on boot
	sha256sum $(TEST_ROOT_SFS) $(TEST_CONFIG_SFS) $(TEST_EXTRA_SFS) >$(CURDIR)/SHA256SUMS.test
	mcopy -i $@ $(CURDIR)/SHA256SUMS.test ::SHA256SUMS
ifdef CKSUM_SIG
	# sign SHA256SUMS with the test key, to test the cksum_pkey= parameter
	ssh-keygen -Y sign -f $(TEST_CKSUM_KEY) -n file $(CURDIR)/SHA256SUMS.test
	mcopy -i $@ $(CURDIR)/SHA256SUMS.test.sig ::SHA256SUMS.sig
endif
	$(RM) $(CURDIR)/SHA256SUMS.test $(CURDIR)/SHA256SUMS.test.sig

$(TEST_PFLASH):
	cp $(OVMF_FD) $@

nfsroot:	clean
	$(MAKE) $(MAKEFLAGS) TGT=nfsroot
	cp $(RAMDISK) netinstall/tftp

$(RAMDISK): $(RD_FILES) Makefile
	cp -T -r $(RD_TMPL) $(RD_DIR)
	env LANG=C ./copy_exe -m $(RD_DIR) $(PROGS)
	test -z "$(DATADIRS)" || cp --parents -r $(DATADIRS) $(RD_DIR)
	test -z "$(DATAFILES)" || cp --parents $(DATAFILES) $(RD_DIR)
	test ! -e "$(RD_DIR)/sbin/udevadm" -o -e "$(RD_DIR)/sbin/udevsettle" || ln -s udevadm "$(RD_DIR)/sbin/udevsettle"
	test -e "$(RD_DIR)/bin/sh" -o ! -e "$(RD_DIR)/bin/busybox" || { ln="$$("$(RD_DIR)/bin/busybox" --help | grep -n ^Currently | cut -f1 -d:)"; for x in $$("$(RD_DIR)/bin/busybox" --help | tail -n+$$(($$ln+1)) | tr -d ,);do ln -s busybox "$(RD_DIR)/bin/$$x";done; }
	test ! -e "$(RD_DIR)/usr/lib/klibc/bin/sh.shared" -o -e "$(RD_DIR)/bin/sh" || ln -s ../usr/lib/klibc/bin/sh.shared "$(RD_DIR)/bin/sh"
	test ! -e "$(RD_DIR)/bin/sh" -o -e "$(RD_DIR)/bin/bash" || ln -s sh "$(RD_DIR)/bin/bash"
	test -z "$(MODS_PRELOAD)" || for mod in $(MODS_PRELOAD);do echo "$$mod" ; done > "$(RD_DIR)/etc/modules.preload"
	test -z "$(DROPBEAR)" || { mkdir -p $(RD_DIR)/etc/dropbear $(RD_DIR)/scripts/rootfs.d; for t in rsa dss;do dropbearkey -t $$t -f $(RD_DIR)/etc/dropbear/dropbear_$${t}_host_key;done; echo "mkdir -p /dev/pts;mount -t devpts none /dev/pts || true; chmod 755 /; dropbear -E -s" >$(RD_DIR)/scripts/rootfs.d/dropbear.sh; }
	test -z "$(SSH_PUBKEY)" || { mkdir -p $(RD_DIR)/.ssh ; echo "$(SSH_PUBKEY)" >$(RD_DIR)/.ssh/authorized_keys ; }
	test -z "$(APPEND)" || echo "$(APPEND)" >$(RD_DIR)/cmdline
	grep -h -o "GROUP=[^ ]*" "$(RD_DIR)/lib/udev/rules.d"/*.rules | sed -e 's/GROUP="\([^"]*\)".*/^\1:/' | sort -u | grep -f - /etc/group | cut -f1-3 -d: | sed -e 's/$$/:/' >"$(RD_DIR)/etc/group"
	test ! -x $(RD_DIR)/lib/systemd/systemd-udevd -o -x $(RD_DIR)/sbin/udevd || mv $(RD_DIR)/lib/systemd/systemd-udevd $(RD_DIR)/sbin/udevd
	env MODDIR=$(MODDIR) KVERS=$(KVERS) ./moddep $(RD_DIR) -r "$(RELAXMODS)" $(sort $(basename $(basename $(notdir $(MODS)))))
	test -z "$(NO_MAKEFLAGS)" || echo "$$MAKEFLAGS" >"$(RD_DIR)/.makeflags"
	(cd "$(RD_DIR)"; find . -not -name . | fakeroot cpio -o -V -H newc) >"$(RAMDISK).tmp"
	gzip -1 <"$(RAMDISK).tmp" >"$(RAMDISK)"
	rm -f "$(RAMDISK).tmp"

$(ISO_DIR):	$(ISO_FILES) ramdisk
	cp -T -r $(ISO_TMPL) $(ISO_DIR)
	ln -sf ../../$(RAMDISK) $(ISO_DIR)/boot/ramdisk
	ln -sf /boot/vmlinuz-$(KVERS) $(ISO_DIR)/boot/vmlinuz
	sed -i -e 's|@iso_label@|$(ISO_LABEL)|g' -e 's|@root_dev@|/vol/$(subst $(space),_,$(ISO_LABEL))|g' -e 's|@last_fs@|$(LAST_FS)|g' -e 's|@fs_parts@|$(subst $(space),+,$(addsuffix .sfs,$(addprefix :boot/,$(SFS_PARTS))))|g' $(ISO_DIR)/boot/grub/menu.lst
	$(RM) $(ISO_DIR)/boot/grub/menu.lste
	sed -i -e 's|@iso_label@|$(ISO_LABEL)|g' $(ISO_DIR)/vmware/livecd.vmx
	$(RM) $(ISO_DIR)/vmware/livecd.vmxe
	@touch $@

$(ISO):	$(ISO_DIR) $(addprefix $(ISO_DIR)/boot/,$(addsuffix .sfs,$(SFS_PARTS))) Makefile
	$(MKISOFS) -f -c boot/boot.catalog -b boot/grub/stage2_eltorito -no-emul-boot -boot-load-size 4 -boot-info-table -V "$(ISO_LABEL)" -o $(ISO) $(ISO_DIR)

$(ISO_DIR)/boot/%.sfs:	$(SFS_DIR)/%/
	fakeroot $(patsubst %,-i%,$(realpath $(SFS_DIR)/fakeroot.sav)) mksquashfs $^ $@ -noappend -e $(SFS_EXCLUDE)

%.sfs:	%/
	fakeroot $(patsubst %,-i%,$(realpath $(dir $@)fakeroot.sav)) mksquashfs $^ $@ -noappend -e $(SFS_EXCLUDE)
	
dbg:
	@echo $(sort $(MODS))
