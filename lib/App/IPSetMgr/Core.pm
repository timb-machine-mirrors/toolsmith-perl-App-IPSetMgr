#!/usr/bin/perl
#################################################################
#################################################################

use strict;


#################################################################
#################################################################
##
## class for process
##
#################################################################
#################################################################

package App::IPSetMgr::Core;

$App::IPSetMgr::Core::VERSION = '1.0';

use Getopt::Object;
use base qw(Getopt::Object);

use Class::Accessorize::Common;
use Proc::Simple::Loop;
use File::DirScan;

use App::IPSetMgr::Util::Timer;
use App::IPSetMgr::Util::IP;

use App::IPSetMgr::Set;
use App::IPSetMgr::Source;

use Module::Pluggable
    search_path => 'App::IPSetMgr::Commands',
    sub_name => '_subcmds',
    except => [ 'App::IPSetMgr::Commands::base_fileload',
                'App::IPSetMgr::Commands::base_fileload_for_set' ],
    #instantiate => 'new',
    require => 1,
    inner => 0,
    ;

use Module::Pluggable
    search_path => 'App::IPSetMgr::Provider',
    sub_name => '_providermods',
    except => ['App::IPSetMgr::Provider::base'],
    require => 1,
    inner => 0,
    ;

use Module::Pluggable
    search_path => 'App::IPSetMgr::Consumer',
    sub_name => '_consumermods',
    except => ['App::IPSetMgr::Consumer::base'],
    require => 1,
    inner => 0,
    ;

use JSON;
use DBI;

use File::Basename;
use File::Watch;

use Time::HiRes qw( gettimeofday tv_interval );

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $new = new App::IPSetMgr::Util::Timer( 'ipsetmgr' );

    my $self = $class->SUPER::new(

            'help|?'            => 0,
            'man'               => 0,
            'verbose|v'         => 0,
            'debug'             => 0,
            'version'           => 0,
	    'timings'		=> 0,

            'database=s'        => '/var/lib/ipsetmgr/ipset.db',

            # All use requires a sub-command
            'command|cmd|c=s'   => undef,

            # For commands that could support a file
            'filename|file|f=s' => undef,

            'format=s'          => 'ipset',

            'force'             => 0,

            # For commands that add/del
            # should result be applied immediately
            'apply'             => 0,

            # commands that deal with block/unblock
            # should check this for mode
            'remove'            => 0,

            # To define entries in a db set entity
            'setname=s'         => undef,

            'comment=s'         => '',
            'source=s'          => '',

            'handler=s'         => undef,
            'name=s'            => undef,

            'consumer=s'        => undef,

            'params=s'          => undef,

            'poll_period|poll-period=i'        => 5,

        );
    $self->AddValues( {
        # replaced with one that covers the database directory once we run
        # just present to allow for path-building to start with
        '_dscan'        => new File::DirScan( 'directory' => '/' ),
        'interactive'   => (-t \*STDERR),

	'_timer'	=> $new,
        'dbh'           => undef,

        'loop'          => undef,

        # A array of Command objects that handle one or more commands
        '_handlers'     => [],

        # a hash of commands and linking info to the above command objects
        '_cmds'         => {},

        # Known modules that provide instance functionality
        '_providers'    => {},
        '_consumers'    => {},

        '_live'         => [],

        '_setsdir'      => undef,
        '_sets'         => {},

        } );

    $self->add_command_handlers( $self, {

            'init'      => 'do_init',

            'list'      => 'set_list',
            'commands'  => 'command_list',

            'addset'    => 'addset',
            'newset'    => 'addset',

            'apply'     => 'apply_sets',

            'consumer'  => 'add_consumer',

            'define'    => 'define_source',
            'enable'    => 'enable_source',
            'disable'   => 'disable_source',
            'sources'   => 'list_sources',

            'live'      => 'live_mode',

            } );

    # Fetch all additional commands
    #my @subs = $self->_subcmds( 'main' => $self );
    #$self->_handlers( \@subs );
    my (@subs,$h);
    foreach( $self->_subcmds )
    {
        #push @subs, new $_( 'main' => $self );
        $h = new $_( 'main' => $self );
        #print $h->Dump;
        #print Dumper($h);
        push @subs, $h;
    }
    $self->_handlers( \@subs );

    # Fetch all input source handlers
    $self->_providers( __mods_to_handler_hash( $self->_providermods ) );
    $self->_consumers( __mods_to_handler_hash( $self->_consumermods ) );

    #print STDERR Dumper( \%ihash );

    return $self;
}

sub
__mods_to_handler_hash
{
    # Fetch all input source handlers
    my ($inp,$bn,%ihash);
    foreach $inp( @_ )
    {
        $bn = $inp;
        $bn =~ s/.*://;
        $ihash{$inp} = $inp;
        $ihash{$bn} = $inp;
    }
    return \%ihash;
}


sub
DESTROY
{
    my $self = shift;
    $self->timer->printend
	if $self->timings && $self->timer;
}

sub
fail
{
    my $self = shift;
    if ($self->debug)
    {
        # Late load since it may never be used
        use Devel::StackTrace;
        my $trace = Devel::StackTrace->new->as_string;
        print STDERR shift. "\n". $trace;
    }
    else
    {
        print STDERR shift. "\n";
    }
    exit 1;
}

sub
print
{
    my $self = shift;
    print join( '', @_ ), "\n";
}

sub
_known_provider_handler
{
    my $self = shift;
    my $nm = shift;
    #print STDERR "_known_provider_handler: ",Dumper( $self->_providers );
    return $self->_providers->{$nm} || undef;
}


sub
add_command_handlers
{
    my $self = shift;
    my $handler = shift;

    my $cmd = shift;

    foreach my $k( keys %$cmd )
    {
        $self->_cmds->{$k} = {
                'handler'   => $handler,
                'method'    => $cmd->{$k},
                'command'   => $k,
            };
    }
}

sub
add_handler
{
    my $self = shift;
    my $srcs = $self->_handlers;
    push @$srcs, @_;
    $self->_handlers( $srcs );
}

sub
newtimer
{
    my $self = shift;
    my $rv = new App::IPSetMgr::Util::Timer( shift );
    $rv->printstart( @_ )
	if $self->timings;
    return $rv;
}

sub
endtimer
{
    my $self = shift;
    my $timer = shift;
    $timer->printend( @_ )
	if $self->timings;
}

sub
run
{
    my $self = shift;

    my ($cmd,$method,$timer);

    $timer = $self->newtimer( 'run' );

    $self->command( 'apply' )
        if ! $self->command && $self->apply;

    $self->command( 'list' )
        if ! $self->command;

    $self->fail( 'Unknown command '.$self->command )
        if ! exists $self->_cmds->{$self->command};

    # Now initialise stuff
    $self->preflight_check( $self->command eq 'init' ) || $self->fail( "Unable to open DB - $!" );

    # and preflight for everybody else
    foreach( @{$self->_handlers} )
    {
        # bounce std flags into handlers
        $_->debug( $self->debug );
        $_->verbose( $self->verbose );
        $_->preflight_check;
    }

    # and on with the meat
    $cmd = $self->_cmds->{$self->command};
    $method = $cmd->{'method'};
    $self->endtimer( $timer, " - applying method $method" );
    #$cmd->{'handler'}->main( undef );
    #print Dumper($cmd->{'handler'});
    #print $cmd->{'handler'}->Dump;
    $cmd->{'handler'}->$method( @_ );
    $self->endtimer( $timer, " - completed method $method" );

    return;
}


#################################################################
#################################################################
##
## somewhat meta, but part of help eventually

sub
command_list
{
    my $self = shift;
    foreach my $cmd( sort keys %{$self->_cmds} )
    {
        print "Command $cmd\n";
    }
}


#################################################################
#################################################################
##
## And a service-like mode

sub
live_mode
{
    my $self = shift;

    my ($sources, @handlers, $input, $class, $source);

    # fetch queue drivers for all queues

    ## Read all active sources as objects
    $sources = $self->_fetch_all_sources( 1, 1 );
    #print Dumper($sources);

    ## instantiate
    foreach $source( @$sources )
    {
        $source->preflight_check;
        push @handlers, $source;
    }

    $self->_live( \@handlers );

    local $| = 1;
    $self->loop( Proc::Simple::Loop->new( 'poll_period', $self->poll_period ) );

    # Setup signal handlers
    $App::IPSetMgr::interrupt = 0;
    $SIG{TERM} = \&_catch_sig;
    $SIG{INT} = \&_catch_sig;
    $App::IPSetMgr::reload = 0;
    $SIG{HUP} = \&_catch_hup;

    $self->sets_go_live( 1 );

    $self->loop->run( \&live_loop, $self );

    $self->print( "completing shutdown" );

    return;
}

sub
_catch_sig
{
    $App::IPSetMgr::interrupt++;
}

sub
_catch_hup
{
    $App::IPSetMgr::reload++;
}

sub
sets_go_live
{
    my $self = shift;
    my $enable = shift;
    # And live mode needs to load any apply any active sets as a first step 
    # And apply all sets so everything is present for the providers
    # and prepare to receive updates
    foreach( values %{$self->_sets} )
    {
        $_->live_mode( $enable );
    }
}

sub
reload_all_sets
{
    my $self = shift;
    foreach( values %{$self->_sets} )
    {
        $_->reload;
    }
}

sub
do_reload
{
    my $self = shift;
    # Apply reload on everything
    $App::IPSetMgr::reload=0;

    foreach( values %{$self->_cmds} )
    {
        $_->handler->reload;
    }
    foreach( @{$self->_live} )
    {
        $_->reload;
    }
    $self->reload_all_sets;
    return;
}


sub
live_loop
{
    my $self = shift;
    $self->loop->stop()
        if $App::IPSetMgr::interrupt;
    $self->do_reload
        if $App::IPSetMgr::reload;

    foreach my $handler( @{$self->_live} )
    {
        $handler->poll;
        last if $App::IPSetMgr::interrupt;
        $self->do_reload
            if $App::IPSetMgr::reload;
        last if $App::IPSetMgr::interrupt;
    }
    $self->loop->stop()
        if $App::IPSetMgr::interrupt;
}




#################################################################
#################################################################

sub
__ip_is_private
{
    my $ip = shift;
    return (   $ip =~ m/^10\./
            or $ip =~ m/^172\.(1[6789]|2[0-9]|3[01])\./
            or $ip =~ m/^192\.168/
            or $ip =~ m/^169\.254/
            or $ip =~ m/^127\./
            or $ip =~ m/^::/
            or $ip =~ m/^fe[0-9a-f]0::/
            or $ip =~ m/^ff[0-9a-f][0-9a-f]::/
           );
}

sub
__pure_ip_family
{
    my $ip = shift;

    my $l = ref($ip) ? $ip : App::IPSetMgr::Util::IP->new( $ip );

    #print Dumper($l);
    print STDERR "IP: $ip - $l\n"
    if ! $l;

    return ( $l->ip, $l->broadcast, $l->family );
}

sub
db_warn
{
    my $self = shift;
    if ( $self->dbh->errstr )
    {
        print STDERR "DB: ", ($_[0] || ''), $self->dbh->errstr, "\n";
        $self->fail if $_[1];
    }
}


#################################################################
#################################################################

sub
_init_dir
{
    my $self = shift;

    my $dir = shift;
    my $desc = shift;

    return 1
        if -d $dir;

    my $parent = dirname($dir);

    $self->fail( "Cannot create $desc directory as parent does not exist\n" )
        if ! -d $parent;

    mkdir $dir, 0700;
    $self->fail( "Cannot create $desc directory - $!" )
        if ! -d $dir;
}

sub
preflight_check
{
    my $self = shift;
    my $init = shift;

    my ($dbh,$dir,$gotdir,$rawsets,$sets);

    $self->_dscan( new File::DirScan( 'directory' => dirname( $self->database ) ) );

    # just in case it was already set
    $dbh = $self->dbh;

    if ( ! $dbh )
    {

        if ( ! -f $self->database )
        {
            $dir = dirname($self->database);
            $gotdir = ( -d $dir );
            if ( ! $init )
            {
                $self->fail( $gotdir
                   ? "Database does not exist and init command not specified\n"
                   : "Directory for database ($dir) does not exist and init command not specified\n"
                   );
            }
            else
            {
                $self->_init_dir( dirname($self->database), 'database' );
            }
            $self->fail( "Directory for database ($dir) does not exist\n" )
                if ! $gotdir;
        }

        $dbh = DBI->connect( 'dbi:SQLite:dbname='.  $self->database,
                                '', '',
                                { RaiseError => 0, PrintError => 0, AutoCommit => 1 },
                                );
        if ($dbh)
        {
            # OK, now we know about it
            $self->set( 'dbh', $dbh );

            $dbh->do( 'create table if not exists sets(
                setname text not null unique,
                comment text
                );' );
            $self->db_warn('failed to create table sets',1);
            $dbh->do( 'create unique index if not exists sets_setname_idx on sets( setname );' );
            $self->db_warn('failed to create index sets_setname_idx on table sets',1);

            # input sources
            $dbh->do( 'create table if not exists sources(
                name text not null unique,
                handler text not null unique,
                filename text,
                source text,
                comment text,
                setname text,
                params_j text,
                active integer default 0
                );' );
            $self->db_warn('failed to create table sources',1);
            $dbh->do( 'create unique index if not exists source_name_idx on sources( name );' );
            $self->db_warn('failed to create index source_name_idx on table sources',1);

            # Now init some sets
            # consumers
            $dbh->do( 'create table if not exists consumers(
                handler text not null,
                setname text not null,
                params_j text,
                active integer default 0
                );' );
            $self->db_warn('failed to create table consumers',1);
            $dbh->do( 'create unique index if not exists consumer_handler_setname_idx on consumers( handler, setname );' );
            $self->db_warn('failed to create index consumer_handler_setname_idx on table consumers',1);

        }
        else
        {
            $self->fail( "Unable to open database - ". $DBI::errstr );
            exit 1;
        }
        $self->set( 'dbh', $dbh );
    }

    # Initialise this every run
    $self->_setsdir( $self->_dscan->build_path( dirname($self->database), '/sets' ) );
    $self->_init_dir( $self->_setsdir, 'sets database' );

    # Load details of all existing sets
    $rawsets = $self->dbh->selectall_arrayref( "SELECT * from sets order by setname", { Slice => {} } );
    $self->db_warn;
    map { $self->_new_set_obj_from_db_row( $_ ); } @$rawsets;

    return $dbh;
}

#################################################################
#################################################################
##
## we will adopt a generic rule for creating objects from
## database rows.
##
## To allow for flexibility in parameters without adding specific
## database columns we will designate columns with names ending
## in _j as JSON (in a canonical form as output from encode_json)
##
## When creating an object we will convert any params_j column
## into the perl form (via decode_json) and remove the params_j
## element from the row hash. The decoded json will be presented
## to the ->new after the row hash (which give the original
## row members precedence.
##
sub
_new_class_object_from_row
{
    my $self = shift;
    my $cls = shift;
    my $row = shift;

    my ($rv,$jrow);

    $jrow = {};
    if ( exists $row->{'params_j'} )
    {
        # decode the stored json
        $jrow = $self->_json_params_decode( $row->{'params_j'} );
        # and drop it out of the rows
        delete $row->{'params_j'};
    }

    print "_new_class_object_from_row: $cls\n", Dumper($row);

    #$rv = new $cls(
    $rv = $cls->new(
                'main'          => $self,
                @_,

                # let the hash in first
                $row,

                # place jparams after (lower precedence)
                $jrow,

                # after everything else so they only provide default
                'debug'         => $self->debug,
                'verbose'       => $self->verbose,
            );

    return $rv;
}

#################################################################
#################################################################
##
## directly set related stuff
##

sub
__valid_setname
{
    shift if ref($_[0]);
    my $v = shift;
    return ( $v =~ m/^[\w_]+$/ );
}

sub
_create_set_record
{
    my $self = shift;
    my $setname = shift;
    my $comment = shift;

    my ($row);

    # cannot use returning clause as primary system only has v3.34 (needs to be v.3.35.0)
    #my $rv = $self->dbh->selectrow_hashref( "insert into sets(setname, comment ) values(?,?)
    #                on conflict (setname) do nothing returning *", undef,
    #            $queue, $comment );

    $self->dbh->do( "insert into sets(setname, comment ) values(?,?)
                    on conflict (setname) do nothing", undef,
                $setname, $comment );
    $self->db_warn( 'Failed set create', 1 );

    $row = $self->dbh->selectrow_hashref( "select * from sets where setname = ?",
                                              { Slice => {} }, $setname
                                          );
    $self->db_warn( 'Failed set create', 1 );

    return $self->_new_set_obj_from_db_row( $row );
}

sub
_new_set_obj_from_db_row
{
    my $self = shift;
    my $row = shift;

    my ($set,$setname);

    $self->fail( "Invalid setname $setname in set record". Dumper( $row ) )
        if ! __valid_setname( $setname = $row->{'setname'} );

    $set = new App::IPSetMgr::Set(
            'main'      => $self,
            'debug'     => $self->debug,
            'verbose'   => $self->verbose,
            'setname'   => $setname,
            'database'  => $self->_dscan->build_path( $self->_setsdir, 'set_'. $setname. '.db' ),
            $row,
            );

    # since we always place these in the known sets, do it immediately
    $self->_sets->{$set->setname} = $set;
    # and run the preflight for the set
    $set->preflight_check;
    return $set;
}

sub
_fetch_all_queues
{
    my $self = shift;
    my $rv = $self->dbh->selectall_arrayref( "SELECT * from sets order by setname", { Slice => {} } );
    $self->db_warn;
    return $rv;
}


sub
_fetch_pure_ip_queue
{
    my $self = shift;
    my $pure_ip = shift;
    my $queue = shift;

    my $rv = $self->dbh->selectrow_hashref( "select * from ip_entries where queue = ? and ip_addr = ?",
                    undef, $queue, $pure_ip );

    return $rv;
}

sub
_fetch_ip_queue
{
    my $self = shift;
    my $ip = shift;
    my $queue = shift;

    my ($pure, $family);

    ($ip, $pure, $family) = __pure_ip_family( $ip );

    return $self->_fetch_pure_ip_queue( $pure, $queue );
}

sub
_fetch_queue_ip_entries
{
    my $self = shift;
    my $queue = shift;
    my $family = shift;
    my $offset = shift;

    my ($t0,$rows,$elapsed);

    $t0 = [gettimeofday];

    if ($offset)
    {
        return undef;
    }

    $rows = $self->dbh->selectall_arrayref(
                "SELECT ip_orig from ip_entries where queue = ? and ip_family = ?",
                { Slice => {} }, $queue, $family );
    $elapsed = tv_interval ( $t0, [gettimeofday]);
    print STDERR "_fetch_queue_ip_entries: offset: $offset  rows: ", scalar(@$rows), " in $elapsed\n";
    $self->db_warn;
    return scalar(@$rows) ? $rows : undef;
}

sub
_apply_queue_family
{
    my $self = shift;
    my $queue = shift;
    my $family = shift;
    my $applyto = shift;

    my ( $sth, $rv, $cnt, $offset, $row, $rows );

    # not got an efficient cursor-like limit/offset
    # syntax worked out yet.
    # will keep this code in preparation, but for
    # now we let the fetch routine grab everything
    # at once, and then nothing.
    $offset = 0;

    while( ( $rows = $self->_fetch_queue_ip_entries( $queue->{'queue'}, $family, $offset ) ) )
    {
        $offset += scalar( @$rows );
        my $t0 = [gettimeofday];
        while( ( $row = shift(@$rows) ) )
        {
            $applyto->apply( $row->{'ip_orig'} );
        };
        my $elapsed = tv_interval ( $t0, [gettimeofday]);
        print STDERR "Applied in $elapsed\n";
    };
    print STDERR "Return\n";

    return;
}


#################################################################
#################################################################
##
## std input validation

sub
require_valid_setname
{
    my $self = shift;
    my $setname = shift || $self->setname;

    $self->fail( 'No set name supplied' )
        if ! defined $setname;

    $self->fail( 'Unknown setname - '. $setname )
        if ! exists $self->_sets->{$setname};

    return $self->_sets->{$setname};
}

sub
_known_consumer_handler
{
    my $self = shift;
    my $nm = shift;
    $self->print( "_known_consumer_handler: ",Dumper( $self->_consumers ) )
        if $self->debug;
    return $self->_consumers->{$nm} || undef;
}

sub
_new_consumer
{
    my $self = shift;
    my $handler = shift;
    my $setname = shift;
    my $params = shift;
    my $active = shift;
    my $fatal = shift;

    my ($class,$set,$params_j,$cleanparams,$cnt,$row);

    # set must exist
    $set = ref($setname) ? $setname : $self->require_valid_setname( $setname );

    # Is consumer handler known ?
    $self->fail( "Unknown consumer handler - ". $handler )
        if ! ( $class = $self->_known_consumer_handler( $handler ) );

    # params must be valid json
    # does not return if invalid
    # but we want the canonical encoding if it does
    $cleanparams = $self->_json_params_decode( $params, 1 );

    $cnt = $self->dbh->do( "insert into consumers(handler,setname,params_j,active) values(?,?,?,?)",
            { Slice => {} }, $class, $set->setname, $cleanparams, $active );
    $self->db_warn( "Unable to insert new consumer for ". $set->setname );

    if ($cnt)
    {
        # Row is new, fetch and add
        $row = $self->dbh->selectrow_hashref( "select * from consumers where handler = ? and setname = ?",
                                              { Slice => {} }, $class, $set->setname,
                                          );
        $self->db_warn;
        $set->add_consumers( $self->_db_consumer_to_object( $row ) );
    }

}

sub
_db_consumer_to_object
{
    my $self = shift;
    my $row = shift;
    my ($consumer);

    # Create new object based on handler as class
    $consumer = $self->_new_class_object_from_row( $row->{'handler'}, $row, @_, );

    $self->fail( "Unable to create consumer from ", Dumper($row) )
        if ! $consumer;
    $self->print( "New consumer: ", $consumer->Dump )
        if $self->debug;

    return $consumer;
}

sub
fetch_set_consumers
{
    my $self = shift;
    my $set = shift;

    my $rows = $self->dbh->selectall_arrayref( "SELECT * from consumers where setname = ?",
                    { Slice => {} }, $set->setname );
    $self->db_warn( "Unable to fetch consumers for ". $set->setname );

    map{ $set->add_consumers( $self->_db_consumer_to_object( $_ ) ); } @$rows;

    return;
}

#################################################################
#################################################################
##
## Commands
##
## Each receives the remaining @ARGV as @_
##
## Should return 0 on success
## non-zero on failure (or exit via fail)
##
#################################################################
#################################################################

sub
add_consumer
{
    my $self = shift;
    $self->_new_consumer( $self->handler, $self->setname, $self->params, 1, 0 );
    return 0;
}

#################################################################
#################################################################
##
## Output list of known sets.
##

sub
set_list
{
    my $self = shift;
    # if params, list contents ??

    #my $rv = $self->_fetch_all_queues();

    foreach ( values %{$self->_sets} )
    {
        print 'Set ', $_->setname, ' - ', $_->comment, "\n";
    }
    return 0;
}

#################################################################
#################################################################
##
## Add new set
##

sub
addset
{
    my $self = shift;

    $self->fail( 'No set name supplied' )
        if ! $self->setname;
    $self->fail( 'Set already exists' )
        if exists $self->_sets->{$self->setname};

    my $rv = $self->_create_set_record( $self->setname, $self->comment );

    if ( $rv && $self->consumer )
    {
        # They have also nominated a consumer
        $self->_new_consumer( $self->consumer, $self->setname, $self->params, 1, 0 );
    }

    print STDERR $rv->Dump
        if $rv;

    return ($rv) ? 0 : 1;
}

sub
apply_sets
{
    my $self = shift;

    my ($sname,$set,@sets);

    foreach $sname( $self->setname, @_ )
    {
        next if ! length($sname);
        if ( $sname eq 'ALL' )
        {
            push @sets, values %{$self->_sets};
        }
        else
        {
            $set = $self->require_valid_setname( $sname );
            push @sets, $set;
        }
    }

    $self->fail( "No valid setnames provided" )
        if ! scalar( @sets );


    my %applied;
    foreach $set( @sets )
    {
        # silently skip if already handled
        next if exists $applied{$set->setname};
        $set->apply_set;
        $applied{$set->setname} = 1;
    }

    return 0;
}

#################################################################
#################################################################

sub
_json_params_encode
{
    my $self = shift;
    my $params = shift || {};

    my ($json,$rv);
    # We have a perl structure
    # convert to JSON or return undef
    #
    $json = JSON->new;
    $json->relaxed(1);

    # for requirements of storage the item must be a plain hash
    $self->fail( "Params are not a hash\n" )
        if ref($params) ne 'HASH';
    $self->fail( "Params are not JSON encodable\n" )
        if ! ( $rv = $json->encode( $params ) );

    return $rv;
}

sub
_json_params_decode
{
    my $self = shift;
    my $params = shift || '{}';
    my $encode = shift || 0;

    my ($json,$rv);
    # We have a text field that should be formatted as JSON.
    # convert to perl or return undef
    #
    $json = JSON->new;
    $json->relaxed(1);

    $self->fail( "Params are not JSON formatted\n" )
        if ! ( $rv = $json->decode( $params ) );

    # If we are syntax checking and want the sanitised result
    return $self->_json_params_encode( $rv )
        if $encode;

    return $rv;
}

sub
_source_as_object
{
    my $self = shift;
    my $row = shift;
    $self->print( "_source_as_object: ", Dumper($row) );

    return $self->_new_class_object_from_row( $row->{'handler'}, $row, @_ );

    #    return App::IPSetMgr::Source->new( 'main', $self,
    #            'params'        => $self->_json_params_decode( $row->{'params_j'} ),
    #            $row,
    #            # defaults if not set in params
    #            'debug'         => $self->debug,
    #            'verbose'       => $self->verbose,
    #        );
}

sub
_fetch_source_by_name
{
    my $self = shift;
    my $nm = shift;
    my $require = shift;

    my $rv = $self->dbh->selectrow_hashref( "select * from sources where name = ?",
                                              { Slice => {} }, $nm
                                          );
    $self->db_warn;
    $rv = $self->_source_as_object( $rv )
        if $rv;
    return $rv;
}

sub
_fetch_all_sources
{
    my $self = shift;
    my ($rv);
    $rv = $_[0]
        ? $self->dbh->selectall_arrayref( "SELECT * from sources where active > 0 order by name", { Slice => {} } )
        : $self->dbh->selectall_arrayref( "SELECT * from sources order by name", { Slice => {} } )
        ;
    $self->db_warn;
    @$rv = map { $self->_source_as_object( $_ ); } @$rv
        if $_[1];
    return $rv;
}


sub
define_source
{
    my $self = shift;

    #
    my ($src,$name,$queue,$handler,$params,$params_j);

    # name must not already exist
    $name = $self->name;
    $self->fail( "Source named $name already exists\n" )
        if ( $src = $self->_fetch_source_by_name( $name ) );

    # if set is named it must exist
    $self->require_valid_setname
        if $self->setname;

    $self->print( "File named ", $self->filename, " does not currently exist - continuing\n" )
        if $self->filename && ! -f $self->filename;

    $handler = $self->handler;
    $self->fail( "Provider handler not defined\n" )
        if ! $self->handler;
    # Is it known ?
    $self->fail( "Unknown provider handler - ". $self->handler )
        if ! ( $handler = $self->_known_provider_handler( $self->handler ) );

    # Need validated params
    # and does it convert to perl ? (and back for storage)
    $params_j = $self->_json_params_decode( $self->params, 1 ); # fails if invalid

    $self->dbh->do( "insert into sources(name,handler,source,comment,setname,filename,params_j,active) values(?,?,?,?,?,?,?,false)", {},
                        $name, $handler, $self->source,
                        $self->comment, $self->setname,
                        $self->filename,
                        $params_j );
    $self->db_warn( "define source failed ", 1 );

    print STDERR "Source $name has been created, inactive\n";
    return 0;
}

sub
__active_string
{
    return ($_[0] ? 'active':'inactive');
}

sub
_set_source_active
{
    my $self = shift;
    my $v = shift;

    my ($name,$src);

    # name must not already exist
    $name = $self->name;
    $self->fail( "Source named $name does not exist\n" )
        if ! ( $src = $self->_fetch_source_by_name( $name ) );

    $self->dbh->do( "update sources set active = ? where name = ?", {}, $v, $name );
    $self->db_warn;

    print STDERR "Source $name is now ", __active_string($v), "\n";
    return 0;
}

sub enable_source  { my $self = shift; return $self->_set_source_active( 1 ); }
sub disable_source { my $self = shift; return $self->_set_source_active( 0 ); }

sub
list_sources
{
    my $self = shift;
    my $sources = $self->_fetch_all_sources;
    map {
        print "$_->{'name'}  $_->{'handler'}  $_->{'source'}  $_->{'comment'}  ",
            __active_string($_->{'active'}), "\n";
    } @$sources;
}

sub
do_init
{
    my $self = shift;
    # If we get this far the database has been correctly initialised.
    # So simply exit with success
    return 0;
}

#################################################################
#################################################################

sub
poddy
{
    my $self = shift;
    use Pod::Usage;
    pod2usage(@_);
}

###############################################################
###############################################################
##
## do the "modulino" thing if not being loaded as a module

__main() if not caller();

sub
__main
{

    my $app = App::IPSetMgr::Core->new();

    $app->Getopts or $app->poddy(2);
    $app->poddy(1) if $app->help;
    $app->poddy(-exitval => 0, -verbose => 2) if $app->man;

    $app->run( @ARGV );
}

#################################################################
#################################################################

1;

#################################################################
#################################################################

__END__

=head1 NAME

B<ipsetmgr> - manage and publich sets of IP/CIDR

=head1 SYNOPSIS

ipsetmgr [options] --command cmd [parameters]


=head1 OPTIONS

=over 8

=back

=head1 VERSION

version 2.0


=cut

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
