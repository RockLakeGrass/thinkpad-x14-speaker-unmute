// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * thinkpad_x14_speaker_unmute - clear the EC speaker-amplifier hard-mute bit
 *				 on the Lenovo ThinkPad X14 Gen 1.
 *
 * On this machine the Embedded Controller comes out of a cold boot with the
 * speaker amplifier hard-mute bit set (EC RAM offset 0x3b, bit 0).  The bit is
 * not exposed through any ACPI object: the DSDT's EC field declaration leaves
 * it unnamed, and no AML method in the firmware clears it.  As a result Linux
 * sees a perfectly configured audio path - the ALC257 codec is detected, the
 * pins are unmuted, ALSA and PipeWire are happy - while the amplifier behind
 * it stays hard-muted, so the built-in speakers are silent.  Headphones,
 * Bluetooth and USB audio are unaffected because they do not go through this
 * amplifier.
 *
 * Firmware clears the bit on resume from S3, which is why the speakers start
 * working after a suspend/resume cycle.
 *
 * This driver clears the bit at load time and again after every resume, using
 * the kernel's own ACPI EC accessors so the write is serialised against every
 * other in-kernel EC user (thinkpad_acpi, battery, thermal, _Qxx handlers)
 * through the EC driver's mutex.
 *
 * See docs/FINDINGS.md in the source repository for the full analysis and the
 * alternatives that were evaluated and rejected.
 */

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/acpi.h>
#include <linux/bits.h>
#include <linux/dmi.h>
#include <linux/init.h>
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/types.h>

#define TPX14_EC_AMP_OFFSET	0x3b
#define TPX14_EC_AMP_MUTE_BIT	0

static bool force;
module_param(force, bool, 0444);
MODULE_PARM_DESC(force,
	"Load even when the DMI allowlist does not match (default: false)");

static unsigned int ec_offset = TPX14_EC_AMP_OFFSET;
module_param(ec_offset, uint, 0444);
MODULE_PARM_DESC(ec_offset,
	"EC RAM offset of the amplifier hard-mute byte (default: 0x3b)");

static unsigned int ec_bit = TPX14_EC_AMP_MUTE_BIT;
module_param(ec_bit, uint, 0444);
MODULE_PARM_DESC(ec_bit,
	"Bit index within that byte, 0-7 (default: 0)");

/*
 * Read the byte, drop the mute bit, write it back.
 *
 * This is deliberately not a blind write: byte 0x3b also carries KBLT
 * (keyboard backlight), HUBS (USB port power) and other live flags, so the
 * other bits must be preserved.  ec_read()/ec_write() each take the ACPI EC
 * driver's mutex, so neither access can interleave with another in-kernel EC
 * transaction; the sequence as a whole is not atomic, but it runs exactly
 * twice per boot and the alternative (an SMI-based read-modify-write through
 * the firmware's \MBEC helper) trades that for a path the firmware itself
 * never exercises under Linux.  See docs/FINDINGS.md.
 */
static void tpx14_clear_mute(const char *when)
{
	u8 val, new_val;
	int err;

	err = ec_read(ec_offset, &val);
	if (err) {
		pr_err("%s: ec_read(0x%02x) failed: %d\n", when, ec_offset, err);
		return;
	}

	if (!(val & BIT(ec_bit))) {
		pr_info("%s: EC[0x%02x]=0x%02x, bit%u already clear\n",
			when, ec_offset, val, ec_bit);
		return;
	}

	new_val = val & ~BIT(ec_bit);

	err = ec_write(ec_offset, new_val);
	if (err) {
		pr_err("%s: ec_write(0x%02x, 0x%02x) failed: %d\n",
		       when, ec_offset, new_val, err);
		return;
	}

	pr_info("%s: EC[0x%02x] 0x%02x -> 0x%02x, speaker amplifier unmuted\n",
		when, ec_offset, val, new_val);
}

static int tpx14_probe(struct platform_device *pdev)
{
	tpx14_clear_mute("boot");
	return 0;
}

static int tpx14_resume(struct device *dev)
{
	tpx14_clear_mute("resume");
	return 0;
}

/*
 * .resume covers S3, .thaw and .restore cover the hibernate paths.  These run
 * in the normal device-resume phase, i.e. in process context and after the
 * ACPI EC has been resumed, so ec_write() is safe to call from here.
 *
 * The struct is spelled out rather than built with SIMPLE_DEV_PM_OPS(): that
 * macro has changed and been deprecated across kernel releases, while an
 * explicit initialiser compiles unchanged from 5.x through 6.x.
 */
static const struct dev_pm_ops tpx14_pm_ops = {
	.resume		= tpx14_resume,
	.thaw		= tpx14_resume,
	.restore	= tpx14_resume,
};

static struct platform_driver tpx14_driver = {
	.driver = {
		.name	= KBUILD_MODNAME,
		.pm	= &tpx14_pm_ops,
	},
	.probe = tpx14_probe,
};

static struct platform_device *tpx14_device;

static const struct dmi_system_id tpx14_dmi_table[] __initconst = {
	{
		.ident = "Lenovo ThinkPad X14 Gen 1",
		.matches = {
			DMI_MATCH(DMI_SYS_VENDOR, "LENOVO"),
			DMI_MATCH(DMI_PRODUCT_VERSION, "ThinkPad X14 Gen 1"),
		},
	},
	{ }
};
MODULE_DEVICE_TABLE(dmi, tpx14_dmi_table);

static int __init tpx14_init(void)
{
	if (ec_offset > 0xff) {
		pr_err("ec_offset 0x%x out of range (0x00-0xff)\n", ec_offset);
		return -EINVAL;
	}

	if (ec_bit > 7) {
		pr_err("ec_bit %u out of range (0-7)\n", ec_bit);
		return -EINVAL;
	}

	if (!dmi_check_system(tpx14_dmi_table)) {
		if (!force) {
			pr_info("no DMI match, not loading (override with force=1)\n");
			return -ENODEV;
		}
		pr_warn("no DMI match, loading anyway because force=1\n");
	}

	tpx14_device = platform_create_bundle(&tpx14_driver, tpx14_probe,
					      NULL, 0, NULL, 0);

	return PTR_ERR_OR_ZERO(tpx14_device);
}

static void __exit tpx14_exit(void)
{
	platform_device_unregister(tpx14_device);
	platform_driver_unregister(&tpx14_driver);
}

module_init(tpx14_init);
module_exit(tpx14_exit);

MODULE_AUTHOR("Hanming Wang");
MODULE_DESCRIPTION("Clear the EC speaker-amplifier hard-mute bit on the ThinkPad X14 Gen 1");
MODULE_LICENSE("GPL");
MODULE_VERSION("1.0.1");
