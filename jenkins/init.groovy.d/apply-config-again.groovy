// Applies casc/jenkins.yaml a second time, once Jenkins has loaded the
// jobs it already had.
//
// Jenkins applies the file early in its start. When its home already
// holds jobs, it then keeps only the jobs it found on disk at the very
// beginning, so a job that jobs/*.groovy has just added is dropped until
// the next restart. Applying the file again after the jobs are loaded
// puts it back. On a new, empty home this changes nothing.
import io.jenkins.plugins.casc.ConfigurationAsCode

ConfigurationAsCode.get().configure()
