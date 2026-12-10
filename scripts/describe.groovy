// Prints what this controller is made of, one fact per line and in a
// fixed order: version, executors, agents, jobs, users, roles and which
// jobs they let the developer start, the ids of its credentials (never
// their values), shared settings, pipeline libraries, plugins.
// scripts/check.sh runs it on the controller and reads the lines. Two
// controllers that print the same thing are set up the same.
import com.cloudbees.plugins.credentials.CredentialsProvider
import com.cloudbees.plugins.credentials.common.StandardCredentials
import com.synopsys.arc.jenkins.plugins.rolestrategy.RoleType
import hudson.slaves.EnvironmentVariablesNodeProperty
import hudson.model.Item
import hudson.model.User
import hudson.security.HudsonPrivateSecurityRealm
import jenkins.model.Jenkins
import org.jenkinsci.plugins.workflow.libs.GlobalLibraries

def jenkins = Jenkins.get()

println "jenkins ${Jenkins.VERSION}"
println "controller executors ${jenkins.numExecutors}"

jenkins.nodes.sort { it.nodeName }.each { node ->
    def state = node.toComputer()?.online ? 'online' : 'offline'
    println "agent ${node.nodeName} executors ${node.numExecutors} labels [${node.labelString}] ${state}"
}

jenkins.items.sort { it.name }.each { job ->
    def digest = hudson.Util.getDigestOf(job.configFile.asString()).take(12)
    println "job ${job.name} ${job.class.simpleName} config ${digest}"
}

// Only accounts that can sign in. Jenkins also keeps a record for each
// person whose commits it has built, and those are not accounts.
User.getAll().findAll { it.getProperty(HudsonPrivateSecurityRealm.Details) != null }
    .collect { it.id }.sort().each { println "user ${it}" }

[global: RoleType.Global, item: RoleType.Project].each { kind, type ->
    def roles = jenkins.authorizationStrategy.getGrantedRolesEntries(type)
    roles.sort { it.key.name }.each { role, members ->
        def who = members.collect { "${it.type.toString().toLowerCase()} ${it.sid}" }.sort().join(', ')
        def can = role.permissions.collect { "${it.group.title}/${it.name}" }.sort().join(', ')
        def where = kind == 'item' ? " on ${role.pattern}" : ''
        println "role ${kind} ${role.name} [${who}] can ${can}${where}"
    }
}

// What the roles come to for the developer account, asked of Jenkins
// itself: which jobs it may start.
def developer = User.getById('developer', false)
if (developer != null) {
    jenkins.items.sort { it.name }.each { job ->
        def may = job.getACL().hasPermission2(developer.impersonate2(), Item.BUILD)
        println "developer may build ${job.name}: ${may}"
    }
}

CredentialsProvider.lookupCredentialsInItemGroup(StandardCredentials, jenkins, null, [])
    .collect { "${it.id} scope ${it.scope}" }.sort().each { println "credential ${it}" }

jenkins.globalNodeProperties.getAll(EnvironmentVariablesNodeProperty).each { property ->
    property.envVars.sort().each { name, value -> println "setting ${name}=${value}" }
}

GlobalLibraries.get().libraries.sort { it.name }.each { library ->
    println "library ${library.name} at ${library.defaultVersion} from ${library.retriever.scm.remote}"
}

jenkins.pluginManager.plugins.collect { "${it.shortName}:${it.version}" }.sort().each {
    println "plugin ${it}"
}

// Nothing to return: the lines above are the answer.
null
